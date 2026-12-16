import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { BACKGROUND_CONTEXT } from "@earendil-works/chord/context";
import { fauxAssistantMessage, fauxProvider, fauxToolCall } from "@earendil-works/pi-ai/providers/faux";
import { createRegistry, defineSignal, defineTask, type ToolRegistration } from "@earendil-works/pi-durable";
import { obj, str } from "@earendil-works/pi-schema";
import { afterEach, describe, expect, it } from "vitest";
import { openDurableHost, type DurableHost } from "../src/host/durable-host.js";

const hosts: DurableHost[] = [];
const directories: string[] = [];
afterEach(async () => {
	await Promise.all(hosts.splice(0).map((host) => host.close()));
	await Promise.all(directories.splice(0).map((directory) => rm(directory, { recursive: true, force: true })));
});

async function open(responses = [fauxAssistantMessage("Hello from faux")], path?: string) {
	const faux = fauxProvider();
	faux.setResponses(responses);
	const host = await openDurableHost({ path, provider: faux.provider, model: faux.getModel().id });
	hosts.push(host);
	return { host, faux };
}

async function database() {
	const directory = await mkdtemp(join(tmpdir(), "durable-host-"));
	directories.push(directory);
	return join(directory, "session.duckdb");
}

describe("DurableHost", () => {
	it("submits, waits, pages entries, reads ordered events and usage without network access", async () => {
		const { host, faux } = await open();
		const submitted = await host.submit({ prompt: "Hello", requestId: "hello" });
		const answer = await host.wait({ submissionId: submitted.submissionId, timeoutMs: 5000 });
		expect(answer.status).toBe("done");
		expect(answer.reply).toBe("Hello from faux");
		expect(answer.conversationId).toBe(submitted.conversationId);
		expect(faux.state.callCount).toBe(1);
		const first = await host.entries({ limit: 1 });
		expect(first.items).toHaveLength(1);
		expect(first.items[0]?.kind).toBe("pi.user");
		expect(first.next).toBeDefined();
		const rest = await host.entries({ cursor: first.next });
		expect(rest.items.some((entry) => entry.id === answer.answerEntryId && entry.kind === "pi.assistant")).toBe(true);
		const events = await host.events();
		expect(events.map((event) => event.entry.id)).toEqual([...first.items, ...rest.items].map((entry) => entry.id));
		expect(events.every((event, index) => index === 0 || event.seq >= events[index - 1]!.seq)).toBe(true);
		const sinceSeq = events[0]!.seq;
		expect(await host.events({ sinceSeq })).toEqual(events.filter((event) => event.seq > sinceSeq));
		expect(Object.keys((await host.usage())!.models)).toHaveLength(1);
		expect(await host.usage({ conversationId: answer.conversationId })).toEqual(answer.usage);
		expect(await host.wait()).toMatchObject({ submissionId: submitted.submissionId, reply: "Hello from faux" });
	});

	it("deduplicates concurrent and settled retries by durable requestId", async () => {
		const { host, faux } = await open();
		const [one, two] = await Promise.all([
			host.submit({ prompt: "one", requestId: "same" }),
			host.submit({ prompt: "one", requestId: "same" }),
		]);
		expect(one.submissionId).toBe(two.submissionId);
		await host.wait({ submissionId: one.submissionId });
		const three = await host.submit({ prompt: "a changed prompt", requestId: "same", model: "not-a-real-model" });
		expect(three.submissionId).toBe(one.submissionId);
		expect(faux.state.callCount).toBe(1);
		expect((await host.entries()).items.filter((entry) => entry.kind === "pi.user")).toHaveLength(1);
	});

	it("forks at an entry, inherits the prefix, and keeps subsequent replies separate", async () => {
		const { host, faux } = await open([fauxAssistantMessage("parent"), fauxAssistantMessage("child")]);
		const submitted = await host.submit({ prompt: "start", requestId: "shared-key" });
		const answer = await host.wait({ submissionId: submitted.submissionId });
		const fork = await host.fork({ atEntryId: answer.answerEntryId });
		expect(fork.conversationId).not.toBe(submitted.conversationId);
		expect((await host.entries({ conversationId: fork.conversationId })).items).toEqual((await host.entries()).items);
		const child = await host.submit({ conversationId: fork.conversationId, prompt: "continue", requestId: "shared-key" });
		expect(child.submissionId).not.toBe(submitted.submissionId);
		expect((await host.wait({ submissionId: child.submissionId })).reply).toBe("child");
		expect((await host.entries()).items.some((entry) => entry.id === (child.submission as { entry?: number }).entry)).toBe(false);
		expect(faux.state.callCount).toBe(2);
	});

	it("reopens a file-backed database with transcript, usage, forks and deduplication intact", async () => {
		const path = await database();
		const { host, faux } = await open(undefined, path);
		const submitted = await host.submit({ prompt: "persist me", requestId: "persistent" });
		const answer = await host.wait({ submissionId: submitted.submissionId });
		const fork = await host.fork();
		const transcript = await host.entries();
		const events = await host.events();
		const usage = await host.usage();
		await host.close();
		const reopened = await open(undefined, path);
		expect(await reopened.host.entries()).toEqual(transcript);
		expect(await reopened.host.events()).toEqual(events);
		expect(await reopened.host.usage()).toEqual(usage);
		expect((await reopened.host.entries({ conversationId: fork.conversationId })).items).toEqual(transcript.items);
		const duplicate = await reopened.host.submit({ prompt: "retry", requestId: "persistent" });
		expect(duplicate.submissionId).toBe(submitted.submissionId);
		expect(await reopened.host.wait({ submissionId: submitted.submissionId })).toEqual(answer);
		expect(reopened.faux.state.callCount).toBe(0);
		expect(faux.state.callCount).toBe(1);
	});

	it("runs configured tools through the faux provider", async () => {
		const faux = fauxProvider();
		faux.setResponses([
			fauxAssistantMessage(fauxToolCall("echo", { text: "tool value" }), { stopReason: "toolUse" }),
			fauxAssistantMessage("tool complete"),
		]);
		const parameters = obj({ text: str() });
		const tool: ToolRegistration<typeof parameters> = {
			name: "echo", description: "Return text", parameters,
			execute: async (args) => ({ content: [{ type: "text", text: args.text }], details: null }),
		};
		const host = await openDurableHost({ provider: faux.provider, tools: [tool] });
		hosts.push(host);
		await host.submit({ prompt: "use echo" });
		expect((await host.wait({ timeoutMs: 5000 })).reply).toBe("tool complete");
		expect((await host.entries()).items.some((entry) => entry.kind === "pi.tool-result")).toBe(true);
		expect(faux.state.callCount).toBe(2);
	});

	it("delivers a signal to a parked task and can abort a parked task", async () => {
		const Answer = defineSignal({ name: "host.answer", version: 1, schema: str() });
		const Park = defineTask<null, { phase: "park" | "answer" }, string>({
			name: "host.park", version: 1, initial: () => ({ phase: "park" }),
			phases: {
				park: (_task, runtime, context) => runtime.commit(() => ({ status: "sleeping", signals: [Answer.key("reply")], checkpoint: { phase: "answer" } }), context),
				answer: async (_task, runtime, context) => {
					const signal = await runtime.readSignal(Answer, "reply", context);
					await runtime.commit(() => ({ status: "terminal", outcome: { status: "completed", result: signal?.kind === "value" ? signal.value : "missing" } }), context);
				},
			},
			abort: (_task, runtime, context) => runtime.commit(() => ({ status: "terminal", outcome: { status: "aborted" } }), context),
		});
		const registry = createRegistry();
		registry.install({ name: "host.tasks", tasks: [Park] });
		const path = await database();
		let host = await openDurableHost({ path, registry, signals: [Answer] });
		hosts.push(host);
		let root = await host.harness.root(BACKGROUND_CONTEXT);
		const create = () => root.commit((tx) => tx.createTask(Park, null, { ownership: { kind: "conversation" } }), BACKGROUND_CONTEXT);
		const taskId = await create();
		await expect.poll(async () => (await host.harness.getTask(taskId, BACKGROUND_CONTEXT))?.state.status).toBe("sleeping");
		await expect(host.wait({ timeoutMs: 10 })).rejects.toThrow("timed out");
		expect((await host.harness.getTask(taskId, BACKGROUND_CONTEXT))?.state.status).toBe("sleeping");
		await host.close();
		host = await openDurableHost({ path, registry, signals: [Answer] });
		hosts.push(host);
		root = await host.harness.root(BACKGROUND_CONTEXT);
		expect(await host.signal({ conversationId: root.id, name: Answer.name, payload: "received" })).toEqual({ taskId, result: "delivered" });
		expect((await host.harness.waitForTask(taskId, BACKGROUND_CONTEXT)).state.outcome).toEqual({ status: "completed", result: "received" });
		const abortId = await create();
		await expect.poll(async () => (await host.harness.getTask(abortId, BACKGROUND_CONTEXT))?.state.status).toBe("sleeping");
		await host.abort({ taskId: abortId });
		expect((await host.harness.waitForTask(abortId, BACKGROUND_CONTEXT)).state.outcome.status).toBe("aborted");
		const conversationTask = await create();
		await host.abort({ conversationId: root.id });
		expect((await host.harness.waitForTask(conversationTask, BACKGROUND_CONTEXT)).state.outcome.status).toBe("aborted");
	});

	it("selects a provider/model for a submission", async () => {
		const first = fauxProvider({ provider: "first", models: [{ id: "one" }] });
		const second = fauxProvider({ provider: "second", models: [{ id: "two" }] });
		second.setResponses([fauxAssistantMessage("second provider")]);
		const host = await openDurableHost({ provider: first.provider, providers: [second.provider] });
		hosts.push(host);
		await host.submit({ prompt: "choose second", provider: "second", model: "two" });
		expect((await host.wait()).reply).toBe("second provider");
		expect(first.state.callCount).toBe(0);
		expect(second.state.callCount).toBe(1);
	});

	it("drains admitted submissions when closing and rejects new work", async () => {
		const path = await database();
		const { host } = await open(undefined, path);
		const pending = host.submit({ prompt: "save before closing", requestId: "admitted" });
		const closing = host.close();
		const submission = await pending;
		await closing;
		await expect(host.submit({ prompt: "too late" })).rejects.toThrow("closed");
		const reopened = await open(undefined, path);
		expect((await reopened.host.submit({ prompt: "retry", requestId: "admitted" })).submissionId).toBe(submission.submissionId);
		expect((await reopened.host.wait({ submissionId: submission.submissionId, timeoutMs: 5000 })).status).toBe("done");
	});

	it("validates IDs, pagination, dispatch methods and submission ownership", async () => {
		const { host } = await open();
		await expect(host.entries({ conversationId: -1 })).rejects.toThrow("conversationId");
		await expect(host.entries({ limit: 0 })).rejects.toThrow("limit");
		await expect(host.wait({ timeoutMs: -1 })).rejects.toThrow("timeoutMs");
		await expect(host.wait({ submissionId: 999999 })).rejects.toThrow("not found");
		await expect(host.fork()).rejects.toThrow("empty conversation");
		await expect(host.dispatch("close" as "usage", {})).rejects.toThrow("Unknown durable host method");
		const submitted = await host.submit({ prompt: "hello" });
		await host.wait();
		const fork = await host.fork();
		await expect(host.wait({ conversationId: fork.conversationId, submissionId: submitted.submissionId })).rejects.toThrow("does not belong");
		expect(await host.dispatch("usage", {})).toEqual(await host.usage());
		await host.close();
		await host.close();
		await expect(host.entries()).rejects.toThrow("closed");
	});

	it("classifies state with a classifier provider and surfaces error stopReason", async () => {
		const classifierProvider = {
			id: "mock-decisions",
			auth: { apiKey: { name: "mock", resolve: async () => ({ auth: { apiKey: "mock-key" } }) } },
			getModels: () => [],
			getAllModels: () => [{
				type: "classifier" as const,
				id: "dec-1",
				name: "Mock Decision",
				api: "pi-decision" as const,
				provider: "mock-decisions",
				baseUrl: "http://localhost",
				reasoning: false,
				input: ["text" as const],
				cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
				contextWindow: 8192,
				maxTokens: 256,
			}],
			stream: () => { throw new Error("not chat"); },
			streamSimple: () => { throw new Error("not chat"); },
			classify: async (model: any, context: any) => {
				if (context.state?.fail) {
					return {
						api: model.api,
						provider: model.provider,
						model: model.id,
						answers: {},
						stopReason: "error" as const,
						errorMessage: "mock classifier boom",
						timestamp: Date.now(),
					};
				}
				return {
					api: model.api,
					provider: model.provider,
					model: model.id,
					answers: {
						topic: { type: "choice" as const, choice: "genomics", probabilities: { genomics: 0.91, clinical: 0.09 }, confidence: 0.91 },
						relevant: { type: "bool" as const, probability: 0.88 },
						quality: { type: "score" as const, score: 0.82, confidence: 0.79 },
					},
					stopReason: "stop" as const,
					timestamp: Date.now(),
				};
			},
		};
		const host = await openDurableHost({ providers: [classifierProvider as any] });
		hosts.push(host);
		const res = await host.dispatch("classify", {
			model: "mock-decisions/dec-1",
			state: { title: "scRNA-seq QC" },
			questions: {
				topic: { type: "choice", instructions: "Topic", criteria: { genomics: "genomics", clinical: "clinical" } },
				relevant: { type: "bool", instructions: "Relevant?", criteria: { true: "Yes", false: "No" } },
				quality: { type: "score", instructions: "Quality", criteria: ["Quality"] },
			},
		}) as any;
		expect(res.answers.topic.choice).toBe("genomics");
		expect(res.answers.relevant.probability).toBe(0.88);
		expect(res.answers.quality.score).toBe(0.82);

		await expect(host.dispatch("classify", {
			model: "mock-decisions/dec-1",
			state: { fail: true },
			questions: { relevant: { type: "bool", instructions: "Relevant?", criteria: { true: "Yes", false: "No" } } },
		})).rejects.toThrow("mock classifier boom");

		await expect(host.dispatch("classify", {
			model: "mock-decisions/missing",
			state: { title: "x" },
			questions: { relevant: { type: "bool", instructions: "Relevant?", criteria: { true: "Yes", false: "No" } } },
		})).rejects.toThrow("Classifier model not found");
	});

	it("supports configure, compact, reset, rename, and sessions listing", async () => {
		const { host } = await open([
			fauxAssistantMessage("turn one"),
			fauxAssistantMessage("compacted summary"),
			fauxAssistantMessage("after reset"),
		]);
		await host.submit({ prompt: "hello" });
		await host.wait();

		const cfg = await host.dispatch("configure", {
			thinkingLevel: "high",
			instructions: "Be concise.",
			maxTurns: 4,
		}) as any;
		expect(cfg.thinkingLevel).toBe("high");
		expect(cfg.instructions).toBe("Be concise.");
		expect(cfg.maxTurns).toBe(4);

		const renamed = await host.dispatch("rename", { name: "analysis-main" }) as any;
		expect(renamed.name).toBe("analysis-main");

		const listed = await host.dispatch("sessions", { limit: 10 }) as any;
		expect(listed.items.length).toBeGreaterThanOrEqual(1);
		expect(listed.items[0].name).toBe("analysis-main");

		const compacted = await host.dispatch("compact", { instructions: "keep key facts" }) as any;
		expect(typeof compacted.taskId).toBe("number");

		const reset = await host.dispatch("reset", { handoff: "continue from summary" }) as any;
		expect(reset.reset).toBe(true);
	});
});
