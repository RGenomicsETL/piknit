import type { Context } from "@earendil-works/chord/context";
import type { JsonValue } from "@earendil-works/chord/json";
import { defineSignal, type SignalToken, type ToolRegistration } from "@earendil-works/pi-durable";
import { arr, bool, int, lit, num, obj, opt, str, union, unknown, unsafe, type Schema } from "@earendil-works/pi-schema";

export type RToolResult = { ok: true; value: JsonValue } | { ok: false; error: string };
export type ParkedRToolJob = {
	callKey: string;
	taskId: number;
	conversationId: number;
	name: string;
	args: JsonValue;
	replay: "safe" | "unsafe";
};

/** Converts plain JSON Schema (as emitted by R's `pi_type_*()`) into a pi-schema Schema. */
export function jsonSchemaToPiSchema(raw: unknown): Schema {
	if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
		return obj({}, { open: true });
	}
	const s = raw as Record<string, unknown>;
	const desc = typeof s.description === "string" ? s.description : undefined;
	if (Array.isArray(s.enum) && s.enum.length > 0) {
		const members = s.enum.map((v) => lit(v as string | number | boolean));
		return members.length === 1 ? members[0]! : union(members as [Schema, Schema, ...Schema[]], desc ? { description: desc } : undefined);
	}
	switch (s.type) {
		case "string": return str(desc ? { description: desc } : undefined);
		case "number": return num(desc ? { description: desc } : undefined);
		case "integer": return int(desc ? { description: desc } : undefined);
		case "boolean": return bool(desc ? { description: desc } : undefined);
		case "array": return arr(s.items ? jsonSchemaToPiSchema(s.items) : unknown(), desc ? { description: desc } : undefined);
		case "object": {
			const props = (s.properties && typeof s.properties === "object" && !Array.isArray(s.properties))
				? (s.properties as Record<string, unknown>) : {};
			const reqSet = new Set(Array.isArray(s.required) ? s.required.map(String) : Object.keys(props));
			const fields: Record<string, Schema | ReturnType<typeof opt>> = {};
			for (const [k, v] of Object.entries(props)) {
				const child = jsonSchemaToPiSchema(v);
				fields[k] = reqSet.has(k) ? child : opt(child);
			}
			const open = s.additionalProperties !== false && Object.keys(fields).length === 0;
			return obj(fields as never, { ...(desc ? { description: desc } : {}), ...(open ? { open: true } : {}) });
		}
		default:
			return obj({}, { open: true });
	}
}

/** Lightweight queue of parked R tool calls waiting for host-side execution. */
export class ParkedJobQueue {
	private readonly jobs = new Map<string, ParkedRToolJob>();
	private readonly waiters = new Set<() => void>();

	push(job: ParkedRToolJob): void {
		this.jobs.set(job.callKey, job);
		for (const wake of this.waiters) wake();
	}

	consume(callKey: string): void {
		this.jobs.delete(callKey);
	}

	peek(conversationId: number): ParkedRToolJob | undefined {
		for (const job of this.jobs.values()) {
			if (job.conversationId === conversationId) return job;
		}
		return undefined;
	}

	waitFor(conversationId: number, context: Context): Promise<ParkedRToolJob> {
		const existing = this.peek(conversationId);
		if (existing) return Promise.resolve(existing);
		return new Promise<ParkedRToolJob>((resolve, reject) => {
			const onAbort = () => {
				this.waiters.delete(check);
				reject(context.abortSignal?.reason ?? new Error("aborted"));
			};
			const check = () => {
				const found = this.peek(conversationId);
				if (found) {
					this.waiters.delete(check);
					context.abortSignal?.removeEventListener("abort", onAbort);
					resolve(found);
				}
			};
			if (context.abortSignal?.aborted) {
				reject(context.abortSignal.reason ?? new Error("aborted"));
				return;
			}
			context.abortSignal?.addEventListener("abort", onAbort, { once: true });
			this.waiters.add(check);
		});
	}
}

export const R_TOOL_RESULT_SIGNAL: SignalToken<RToolResult> = defineSignal({
	name: "piknit.r-tool-result", version: 1,
	schema: unsafe<RToolResult>(union([
		obj({ ok: lit(true), value: unknown() }, { open: true }),
		obj({ ok: lit(false), error: str() }, { open: true }),
	])),
});

export function createParkedRTool(spec: {
	name: string;
	description: string;
	parameters: Schema;
	replay: "safe" | "unsafe";
	onJob?: (job: ParkedRToolJob) => void | Promise<void>;
}): { tool: ToolRegistration; signal: SignalToken<RToolResult> } {
	const signal = R_TOOL_RESULT_SIGNAL;
	const tool: ToolRegistration = {
		name: spec.name, description: spec.description, parameters: spec.parameters, replay: spec.replay,
		async execute(args, api, context) {
			const callKey = await api.memo("piknit.r.call-key", `${api.taskId}/${api.callId}`, context);
			const received = await api.readSignal(signal, callKey, context);
			if (received?.kind === "value") {
				const result = received.value;
				if (result.ok && result.value && typeof result.value === "object" && !Array.isArray(result.value) &&
					Array.isArray((result.value as Record<string, unknown>).__piknit_content)) {
					return {
						output: (result.value as Record<string, unknown>).__piknit_content as never,
						isError: false,
					};
				}
				return {
					output: [{ type: "text", text: result.ok ? JSON.stringify(result.value) : result.error }],
					isError: !result.ok,
				};
			}
			if (received?.kind === "expired") {
				return { output: [{ type: "text", text: "R tool result signal expired" }], isError: true };
			}
			const notified = await api.memo<boolean>("piknit.r.notified", context);
			if (spec.replay === "safe" || !notified) {
				// Record intent before invoking an unsafe callback: a lost notification needs external recovery.
				if (spec.replay === "unsafe") await api.memo("piknit.r.notified", true, context);
				await spec.onJob?.({
					callKey, taskId: api.taskId, conversationId: api.conversationId,
					name: spec.name, args: args as JsonValue, replay: spec.replay,
				});
			}
			return { kind: "sleep", signals: [signal.key(callKey)] };
		},
	};
	return { tool, signal };
}
