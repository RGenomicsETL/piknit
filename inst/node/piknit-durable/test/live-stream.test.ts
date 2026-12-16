import { fauxAssistantMessage, fauxProvider, fauxToolCall } from "@earendil-works/pi-ai/providers/faux";
import type { ToolRegistration } from "@earendil-works/pi-durable";
import { obj, str } from "@earendil-works/pi-schema";
import { afterEach, describe, expect, it } from "vitest";
import { openDurableHost, type DurableHost } from "../src/host/durable-host.ts";
import { streamDurableTurn } from "../src/host/live-stream.ts";

const hosts: DurableHost[] = [];
afterEach(async () => {
	await Promise.all(hosts.splice(0).map((host) => host.close()));
});

const REPLY = "The quick brown fox jumps over the lazy dog, then naps in the warm afternoon sun.";

async function open(responses: Parameters<ReturnType<typeof fauxProvider>["setResponses"]>[0], tools?: ToolRegistration[]) {
	const faux = fauxProvider({ tokensPerSecond: 200, tokenSize: { min: 2, max: 4 } });
	faux.setResponses(responses);
	const host = await openDurableHost({
		provider: faux.provider, model: faux.getModel().id, tools,
		harnessOptions: { settings: { progress: { partialIntervalMs: 0 } } },
	});
	hosts.push(host);
	return { host, faux };
}

describe("streamDurableTurn", () => {
	it("emits incremental deltas before settlement that concatenate to the reply", async () => {
		const { host } = await open([fauxAssistantMessage(REPLY)]);
		const deltas: string[] = [];
		let partial = 0; // deltas seen while the answer was still incomplete
		const result = await streamDurableTurn(host, { prompt: "stream please", timeoutMs: 5000 }, (delta) => {
			deltas.push(delta);
			if (deltas.join("").length < REPLY.length) partial++;
		});
		expect(result.status).toBe("done");
		expect(result.reply).toBe(REPLY);
		expect(partial).toBeGreaterThan(1);
		expect(deltas.join("")).toBe(REPLY);
	});

	it("streams only new text on a second turn and detaches afterwards", async () => {
		const { host } = await open([fauxAssistantMessage("first answer"), fauxAssistantMessage(REPLY)]);
		const first: string[] = [];
		await streamDurableTurn(host, { prompt: "one" }, (d) => first.push(d));
		expect(first.join("")).toBe("first answer");
		const second: string[] = [];
		const result = await streamDurableTurn(host, { prompt: "two" }, (d) => second.push(d));
		expect(second.join("")).toBe(REPLY);
		expect(result.reply).toBe(REPLY);
		expect(first.join("")).toBe("first answer");
	});

	it("restarts the stream for the answer after a tool round", async () => {
		const parameters = obj({ text: str() });
		const tool: ToolRegistration<typeof parameters> = {
			name: "echo", description: "Return text", parameters,
			execute: async (args) => ({ content: [{ type: "text", text: args.text }], details: null }),
		};
		const { host } = await open([
			fauxAssistantMessage([{ type: "text", text: "Checking. " }, fauxToolCall("echo", { text: "x" })], { stopReason: "toolUse" }),
			fauxAssistantMessage(REPLY),
		], [tool]);
		const deltas: string[] = [];
		const result = await streamDurableTurn(host, { prompt: "use echo" }, (d) => deltas.push(d));
		expect(result.reply).toBe(REPLY);
		expect(deltas.join("").endsWith(REPLY)).toBe(true);
	});
});
