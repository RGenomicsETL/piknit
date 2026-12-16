import { BACKGROUND_CONTEXT, withCancel } from "@earendil-works/chord/context";
import type { JsonValue } from "@earendil-works/chord/json";
import type { ClassifierApi, ClassifierModel, ClassifierQuestion, ClassifierResult, ImageContent, JsonObject } from "@earendil-works/pi-ai";
import { createModels, type MutableModels, type Provider } from "@earendil-works/pi-ai/models";
import {
	Harness, LiveDoc, UsageDoc, createRegistry,
	type Conversation, type ConversationId, type Cursor, type EntryId, type EntryRecord,
	type HarnessOptions, type LiveState, type ModelRef, type PromptSection, type Registry,
	type SignalToken, type SubmissionId, type TaskId, type ToolRegistration,
} from "@earendil-works/pi-durable";
import { DucknngStorage, type DucknngStorageOptions } from "../storage/ducknng-storage.ts";
import type { ParkedJobQueue } from "./r-tools.ts";

export type DurableHostOptions = {
	path?: string;
	storageOptions?: DucknngStorageOptions;
	models?: MutableModels;
	provider?: Provider;
	providers?: readonly Provider[];
	model?: string | ModelRef;
	tools?: readonly ToolRegistration[];
	sections?: readonly PromptSection[];
	registry?: Registry;
	/** Signal definitions used by installed tasks. name identifies the signal kind. */
	signals?: readonly SignalToken<unknown>[];
	/** Optional queue of parked R tool jobs yielded by wait() for host-side execution. */
	parkedJobs?: ParkedJobQueue;
	harnessOptions?: Omit<HarnessOptions, "models" | "registry" | "readOnly">;
};

export type ConversationParams = { conversationId?: number };
export type SubmitParams = ConversationParams & {
	prompt: string;
	requestId?: string;
	model?: string | ModelRef;
	provider?: string;
};
export type WaitParams = ConversationParams & {
	submissionId?: number;
	timeoutMs?: number;
	/** When true, wait() yields incremental `{ status: "delta", delta, seenText }` chunks from LiveDoc. */
	stream?: boolean;
	/** Previously emitted partial assistant text for incremental delta calculation. */
	seenText?: string;
};
export type SignalParams = ConversationParams & {
	taskId?: number;
	name: string;
	/** Defaults to the matching parked key, or name when delivering before a sleep. */
	key?: string;
	payload: JsonValue;
};
export type ClassifyParams = {
	state: JsonObject;
	questions: Record<string, ClassifierQuestion>;
	model?: string | ModelRef;
	provider?: string;
	images?: ImageContent[];
};
export type HostMethodParams = {
	submit: SubmitParams;
	wait: WaitParams;
	events: ConversationParams & { sinceSeq?: number };
	signal: SignalParams;
	abort: ConversationParams & { taskId?: number };
	fork: ConversationParams & { atEntryId?: number };
	entries: ConversationParams & { limit?: number; cursor?: Cursor };
	usage: ConversationParams;
	classify: ClassifyParams;
};

export const DURABLE_HOST_METHODS = ["submit", "wait", "events", "signal", "abort", "fork", "entries", "usage", "classify"] as const;
export type HostMethod = typeof DURABLE_HOST_METHODS[number];

function id<T extends number>(value: number, label: string): T {
	if (!Number.isSafeInteger(value) || value < 0) throw new RangeError(`${label} must be a nonnegative safe integer`);
	return value as T;
}

function replyText(entry: EntryRecord | undefined): string {
	const lines: string[] = [];
	for (const message of entry?.model ?? []) {
		if (message.role !== "assistant") continue;
		for (const block of message.content) {
			if (block.type === "text") lines.push(block.text);
		}
	}
	return lines.join("\n");
}

function livePartialText(live: Readonly<LiveState>): string | undefined {
	const content = live.generation?.message?.content;
	if (!content) return undefined;
	return content.flatMap((block) => block.type === "text" ? [block.text] : []).join("\n");
}

function nextLiveDelta(current: string, seen: string): string {
	if (current === seen) return "";
	return current.startsWith(seen) ? current.slice(seen.length) : current;
}

/** A single writer owning a Harness and its DuckDB storage. */
export class DurableHost {
	readonly harness: Harness;
	readonly storage: DucknngStorage;
	private readonly models: MutableModels;
	private readonly options: DurableHostOptions;
	private closing?: Promise<void>;
	private submissions: Promise<unknown> = Promise.resolve();

	constructor(
		harness: Harness,
		storage: DucknngStorage,
		models: MutableModels,
		options: DurableHostOptions,
	) {
		this.harness = harness;
		this.storage = storage;
		this.models = models;
		this.options = options;
	}

	private async conversation(conversationId?: number, admitted = false): Promise<Conversation> {
		if (this.closing && !admitted) throw new Error("DurableHost is closed");
		if (conversationId === undefined) return this.harness.root(BACKGROUND_CONTEXT);
		const conversation = await this.harness.conversation(id<ConversationId>(conversationId, "conversationId"), BACKGROUND_CONTEXT);
		if (!conversation) throw new Error(`Conversation ${conversationId} not found`);
		return conversation;
	}

	/** requestId is scoped to the conversation and remains valid after reopen. */
	submit(params: SubmitParams) {
		if (this.closing) return Promise.reject(new Error("DurableHost is closed"));
		const operation = this.submissions.then(async () => {
			if (typeof params.prompt !== "string") throw new TypeError("prompt must be a string");
			const conversation = await this.conversation(params.conversationId, true);
			const existing = params.requestId === undefined ? undefined
				: await this.storage.submissionByRequest(conversation.id, params.requestId, BACKGROUND_CONTEXT);
			if (existing) return { conversationId: conversation.id, submissionId: existing.id, submission: existing };
			if (params.model !== undefined || params.provider !== undefined) {
				const current = (await conversation.agent(BACKGROUND_CONTEXT)).model;
				let model: { provider?: string; modelId?: string };
				if (typeof params.model === "object") {
					model = params.model;
				} else if (typeof params.model === "string" && params.provider === undefined && params.model.includes("/")) {
					const slash = params.model.indexOf("/");
					model = { provider: params.model.slice(0, slash), modelId: params.model.slice(slash + 1) };
				} else {
					model = {
						provider: params.provider ?? current?.provider,
						modelId: params.model ?? current?.modelId,
					};
				}
				if (!model.provider || !model.modelId) throw new Error("Both provider and model must be configured");
				await conversation.configure({ model: model as ModelRef }, BACKGROUND_CONTEXT);
			}
			const submission = await conversation.submit({ type: "input", content: params.prompt, requestId: params.requestId }, BACKGROUND_CONTEXT);
			return { conversationId: conversation.id, submissionId: submission.id, submission: await submission.status(BACKGROUND_CONTEXT) };
		});
		this.submissions = operation.catch(() => {});
		return operation;
	}

	async wait(params: WaitParams = {}) {
		if (params.timeoutMs !== undefined && (!Number.isFinite(params.timeoutMs) || params.timeoutMs < 0 || params.timeoutMs > 2_147_483_647)) {
			throw new RangeError("timeoutMs must be between 0 and 2147483647");
		}
		const { context, cancel } = withCancel(BACKGROUND_CONTEXT);
		const timer = params.timeoutMs === undefined ? undefined
			: setTimeout(() => cancel(new Error("DurableHost wait timed out")), params.timeoutMs);
		try {
			const stored = params.submissionId === undefined ? undefined
				: await this.storage.submission(id<SubmissionId>(params.submissionId, "submissionId"), context);
			if (params.submissionId !== undefined && !stored) throw new Error(`Submission ${params.submissionId} not found`);
			if (stored && params.conversationId !== undefined && stored.conversationId !== params.conversationId) {
				throw new Error("Submission does not belong to conversation");
			}
			const conversation = await this.conversation(params.conversationId ?? stored?.conversationId);
			const latest = stored ?? (await this.storage.scanSubmissions({ conversationId: conversation.id, order: "descending" }, 1, undefined, context)).items[0];
			const submission = latest ? await this.harness.submission(latest.id, context) : undefined;
			const parkedJobs = this.options.parkedJobs;
			if (submission && (parkedJobs || params.stream)) {
				if (parkedJobs) {
					const existingJob = parkedJobs.peek(conversation.id);
					if (existingJob) {
						return {
							conversationId: conversation.id,
							submissionId: latest?.id,
							status: "tool_call" as const,
							job: existingJob,
						};
					}
				}
				const contenders: Promise<
					| { kind: "settled"; settled: Awaited<ReturnType<typeof submission.wait>> }
					| { kind: "tool_call"; job: NonNullable<ReturnType<NonNullable<typeof parkedJobs>["peek"]>> }
					| { kind: "delta"; delta: string; seenText: string }
				>[] = [
					submission.wait(context).then((settled) => ({ kind: "settled" as const, settled })),
				];
				if (parkedJobs) {
					contenders.push(parkedJobs.waitFor(conversation.id, context).then((job) => ({ kind: "tool_call" as const, job })));
				}
				let detachLive: (() => void) | undefined;
				if (params.stream) {
					const seen = params.seenText ?? "";
					const deltaPromise = new Promise<{ kind: "delta"; delta: string; seenText: string }>((resolve, reject) => {
						let done = false;
						const check = (live: Readonly<LiveState>) => {
							if (done) return;
							const current = livePartialText(live);
							if (current === undefined) return;
							const delta = nextLiveDelta(current, seen);
							if (delta) {
								done = true;
								resolve({ kind: "delta", delta, seenText: current });
							}
						};
						this.harness.observeDoc(LiveDoc, conversation.id, {
							advance(call) {
								if (call.kind === "value") check(call.value);
							},
							end() {},
						}, context).then((obs) => {
							if (!obs) return;
							detachLive = () => obs.detach();
							if (done) {
								obs.detach();
								return;
							}
							check(obs.value);
						}, (err) => {
							if (!done) reject(err);
						});
					});
					contenders.push(deltaPromise);
				}
				try {
					const race = await Promise.race(contenders);
					if (race.kind === "tool_call") {
						return {
							conversationId: conversation.id,
							submissionId: latest?.id,
							status: "tool_call" as const,
							job: race.job,
						};
					}
					if (race.kind === "delta") {
						return {
							conversationId: conversation.id,
							submissionId: latest?.id,
							status: "delta" as const,
							delta: race.delta,
							seenText: race.seenText,
						};
					}
					const settled = race.settled;
					const answerEntryId = settled.answer;
					const answer = answerEntryId === undefined ? undefined : await this.storage.entry(conversation.id, answerEntryId, context);
					return {
						conversationId: conversation.id,
						submissionId: settled.id,
						status: settled.status,
						reply: replyText(answer?.entry),
						answerEntryId,
						submission: settled,
						usage: await this.harness.snapshot(UsageDoc, conversation.id, context),
					};
				} finally {
					detachLive?.();
				}
			}
			const settled = submission ? await submission.wait(context) : undefined;
			if (!submission) await conversation.waitForIdle(context);
			const answerEntryId = settled?.answer;
			const answer = answerEntryId === undefined ? undefined : await this.storage.entry(conversation.id, answerEntryId, context);
			return {
				conversationId: conversation.id,
				submissionId: settled?.id,
				status: settled?.status ?? "idle",
				reply: replyText(answer?.entry),
				answerEntryId,
				submission: settled,
				usage: await this.harness.snapshot(UsageDoc, conversation.id, context),
			};
		} finally {
			clearTimeout(timer);
			cancel();
		}
	}

	async entries(params: HostMethodParams["entries"] = {}) {
		const conversation = await this.conversation(params.conversationId);
		const limit = params.limit ?? 100;
		if (!Number.isSafeInteger(limit) || limit < 1) throw new RangeError("limit must be a positive safe integer");
		return conversation.entries({ order: "ascending" }, limit, params.cursor, BACKGROUND_CONTEXT);
	}

	/** Persisted transcript events, strictly after sinceSeq, ordered by (seq, entry.id). */
	async events(params: HostMethodParams["events"] = {}) {
		const since = id(params.sinceSeq ?? 0, "sinceSeq");
		const conversation = await this.conversation(params.conversationId);
		const events: { seq: number; type: "entry"; entry: EntryRecord }[] = [];
		let cursor: Cursor | undefined;
		do {
			const page = await conversation.entries({ order: "ascending" }, 256, cursor, BACKGROUND_CONTEXT);
			for (const entry of page.items) {
				const stored = await this.storage.entry(conversation.id, entry.id, BACKGROUND_CONTEXT);
				if (stored && stored.commitSeq > since) events.push({ seq: stored.commitSeq, type: "entry", entry: stored.entry });
			}
			cursor = page.next;
		} while (cursor);
		return events.sort((a, b) => a.seq - b.seq || a.entry.id - b.entry.id);
	}

	async signal(params: SignalParams) {
		const token = this.options.signals?.find((signal) => signal.name === params.name);
		if (!token) throw new Error(`Signal ${params.name} is not registered`);
		const conversation = params.conversationId === undefined && params.taskId !== undefined
			? undefined
			: await this.conversation(params.conversationId);
		const requestedTaskId = params.taskId === undefined ? undefined : id<TaskId>(params.taskId, "taskId");

		const inspected = await this.harness.inspect(BACKGROUND_CONTEXT);
		const tasks = inspected.tasks.filter(({ record }) =>
			(requestedTaskId === undefined || record.id === requestedTaskId) &&
			(conversation === undefined || record.conversationId === conversation.id),
		);
		const matches: Array<{ taskId: TaskId; key: string }> = [];
		for (const { record } of tasks) {
			if (record.state.status !== "sleeping") continue;
			for (const s of record.state.signals ?? []) {
				if (s.signal === params.name && (params.key === undefined || s.key === params.key)) {
					matches.push({ taskId: record.id, key: s.key });
				}
			}
		}
		if (matches.length > 1) throw new Error("Signal target is ambiguous; specify taskId and key");
		const match = matches[0];
		if (!match && requestedTaskId === undefined) throw new Error("No task is waiting for this signal");
		if (!match && conversation && tasks.length === 0) throw new Error("Task does not belong to conversation");

		const taskId = match?.taskId ?? requestedTaskId!;
		const key = match?.key ?? params.key ?? params.name;
		const result = await this.harness.signal(taskId, token, key, params.payload, BACKGROUND_CONTEXT);
		this.options.parkedJobs?.consume(key);
		return { taskId, result };
	}

	async abort(params: HostMethodParams["abort"] = {}) {
		if (params.taskId !== undefined) {
			const taskId = id<TaskId>(params.taskId, "taskId");
			if (params.conversationId !== undefined) {
				const task = await this.harness.getTask(taskId, BACKGROUND_CONTEXT);
				if (!task || task.conversationId !== params.conversationId) throw new Error("Task does not belong to conversation");
			}
			return { taskId, result: await this.harness.abortTask(taskId, BACKGROUND_CONTEXT) };
		}
		const conversation = await this.conversation(params.conversationId);
		await conversation.abort(BACKGROUND_CONTEXT);
		return { conversationId: conversation.id, result: "aborted" as const };
	}

	async fork(params: HostMethodParams["fork"] = {}) {
		const conversation = await this.conversation(params.conversationId);
		const at = params.atEntryId === undefined
			? (await conversation.entries({}, 1, undefined, BACKGROUND_CONTEXT)).items[0]?.id
			: id<EntryId>(params.atEntryId, "atEntryId");
		if (at === undefined) throw new Error("Cannot fork an empty conversation");
		const fork = await conversation.fork(at, { ownership: { kind: "ownerless" } }, BACKGROUND_CONTEXT);
		return { conversationId: fork.id, parentConversationId: conversation.id, atEntryId: at };
	}

	async usage(params: ConversationParams = {}) {
		if (params.conversationId === undefined) return this.harness.usage(BACKGROUND_CONTEXT);
		const conversation = await this.conversation(params.conversationId);
		return this.harness.snapshot(UsageDoc, conversation.id, BACKGROUND_CONTEXT);
	}

	async classify(params: ClassifyParams): Promise<ClassifierResult> {
		if (this.closing) throw new Error("DurableHost is closed");
		if (!params.state || typeof params.state !== "object" || Array.isArray(params.state)) {
			throw new TypeError("classify requires a JSON object `state`");
		}
		if (!params.questions || typeof params.questions !== "object" || Array.isArray(params.questions) ||
			Object.keys(params.questions).length === 0) {
			throw new TypeError("classify requires a non-empty `questions` object");
		}
		const rawModel = params.model ?? this.options.model;
		let providerId = params.provider;
		let modelId: string | undefined;
		if (typeof rawModel === "string") {
			const slash = rawModel.indexOf("/");
			if (slash > 0 && slash < rawModel.length - 1) {
				providerId = rawModel.slice(0, slash);
				modelId = rawModel.slice(slash + 1);
			} else {
				modelId = rawModel;
			}
		} else if (rawModel && typeof rawModel === "object") {
			providerId = rawModel.provider;
			modelId = rawModel.modelId;
		}
		let found: ClassifierModel<ClassifierApi> | undefined;
		if (providerId && modelId) {
			found = this.models.getModelOfType("classifier", providerId, modelId);
		} else if (modelId) {
			found = this.models.getModelsOfType("classifier").find((m) => m.id === modelId);
		}
		if (!found) {
			throw new Error(`Classifier model not found: ${providerId ? `${providerId}/` : ""}${modelId ?? "(none)"}`);
		}
		const result = await this.models.classify(found, {
			state: params.state,
			questions: params.questions,
			...(params.images ? { images: params.images } : {}),
		}, {});
		if (result.stopReason === "error") {
			throw new Error(result.errorMessage ?? "Classifier request failed");
		}
		return result;
	}

	/** Transport adapters may expose only these methods, not arbitrary host properties. */
	dispatch<M extends HostMethod>(method: M, params: HostMethodParams[M]): Promise<unknown> {
		const handlers: { [K in HostMethod]: (p: HostMethodParams[K]) => Promise<unknown> } = {
			submit: (p) => this.submit(p),
			wait: (p) => this.wait(p),
			events: (p) => this.events(p),
			signal: (p) => this.signal(p),
			abort: (p) => this.abort(p),
			fork: (p) => this.fork(p),
			entries: (p) => this.entries(p),
			usage: (p) => this.usage(p),
			classify: (p) => this.classify(p),
		};
		const handler = Object.hasOwn(handlers, method) ? handlers[method] : undefined;
		if (!handler) return Promise.reject(new Error(`Unknown durable host method: ${String(method)}`));
		return handler(params);
	}

	close(): Promise<void> {
		return this.closing ??= this.submissions.then(() => this.harness.close(BACKGROUND_CONTEXT));
	}
}

export async function openDurableHost(options: DurableHostOptions = {}): Promise<DurableHost> {
	const models = options.models ?? createModels();
	for (const provider of [...(options.providers ?? []), ...(options.provider ? [options.provider] : [])]) models.setProvider(provider);
	const first = options.provider?.getModels()[0] ?? options.providers?.[0]?.getModels()[0];
	const model = typeof options.model === "object" ? options.model
		: first ? { provider: first.provider, modelId: options.model ?? first.id } : undefined;
	if (typeof options.model === "string" && !model) throw new Error("A string model requires a provider; otherwise use { provider, modelId }");
	const registry = options.registry ?? createRegistry();
	if (options.tools?.length || options.sections?.length) {
		registry.install({
			name: "durable-host.extensions",
			tools: options.tools,
			sections: options.sections,
		});
	}
	const storage = await DucknngStorage.open(options.path, options.storageOptions);
	let harness: Harness | undefined;
	try {
		harness = await Harness.open(storage, { ...options.harnessOptions, models, registry }, BACKGROUND_CONTEXT);
		await harness.root(BACKGROUND_CONTEXT, { agent: model ? { model } : undefined });
		harness.resume();
		return new DurableHost(harness, storage, models, options);
	} catch (error) {
		if (harness) await harness.close(BACKGROUND_CONTEXT);
		else await storage.close(BACKGROUND_CONTEXT);
		throw error;
	}
}
