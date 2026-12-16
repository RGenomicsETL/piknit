import type { JsonValue } from "@earendil-works/chord/json";
import { defineSignal, type SignalToken, type ToolRegistration } from "@earendil-works/pi-durable";
import { lit, obj, str, union, unknown, unsafe, type Schema } from "@earendil-works/pi-schema";

export type RToolResult = { ok: true; value: JsonValue } | { ok: false; error: string };
export type ParkedRToolJob = {
	callKey: string;
	taskId: number;
	conversationId: number;
	name: string;
	args: JsonValue;
	replay: "safe" | "unsafe";
};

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
