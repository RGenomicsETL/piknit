import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { BACKGROUND_CONTEXT } from "@earendil-works/chord/context";
import { fauxAssistantMessage, fauxProvider, fauxToolCall } from "@earendil-works/pi-ai/providers/faux";
import type { TaskId } from "@earendil-works/pi-durable";
import { obj, str } from "@earendil-works/pi-schema";
import { afterEach, describe, expect, it } from "vitest";
import { openDurableHost, type DurableHost } from "../src/host/durable-host.ts";
import { createParkedRTool, type ParkedRToolJob, type RToolResult } from "../src/host/r-tools.ts";

const hosts: DurableHost[] = [];
const directories: string[] = [];
afterEach(async () => {
	await Promise.all(hosts.splice(0).map((host) => host.close()));
	await Promise.all(directories.splice(0).map((path) => rm(path, { recursive: true, force: true })));
});

async function parked(host: DurableHost, job: ParkedRToolJob) {
	await expect.poll(async () => (await host.harness.getTask(job.taskId as TaskId, BACKGROUND_CONTEXT))?.state.status).toBe("sleeping");
}

function setup(replay: "safe" | "unsafe", result: RToolResult) {
	const jobs: ParkedRToolJob[] = [];
	const registration = createParkedRTool({
		name: "r_echo", description: "Echo from R", parameters: obj({ text: str() }), replay,
		onJob: async (job) => { jobs.push(job); },
	});
	const faux = fauxProvider();
	faux.setResponses([
		fauxAssistantMessage(fauxToolCall("r_echo", { text: "hello" }), { stopReason: "toolUse" }),
		(context) => {
			const output = context.messages.find((message) => message.role === "toolResult");
			expect(output).toMatchObject({
				isError: !result.ok,
				content: [{ type: "text", text: result.ok ? JSON.stringify(result.value) : result.error }],
			});
			return fauxAssistantMessage("R finished");
		},
	]);
	return { jobs, registration, faux };
}

describe("parked R tools", () => {
	it.each(["safe", "unsafe"] as const)("delivers a serialized %s tool result to the model", async (replay) => {
		const result: RToolResult = { ok: true, value: { text: "hello", count: 2 } };
		const { jobs, registration, faux } = setup(replay, result);
		const host = await openDurableHost({ provider: faux.provider, tools: [registration.tool], signals: [registration.signal] });
		hosts.push(host);
		const submitted = await host.submit({ prompt: "run R" });
		await expect.poll(() => jobs.length).toBe(1);
		const job = jobs[0]!;
		expect(job).toMatchObject({ name: "r_echo", args: { text: "hello" }, replay, conversationId: submitted.conversationId });
		await parked(host, job);
		expect(await host.signal({ name: registration.signal.name, key: job.callKey, payload: result })).toMatchObject({ result: "delivered" });
		expect(await host.wait({ submissionId: submitted.submissionId, timeoutMs: 5000 })).toMatchObject({ status: "done", reply: "R finished" });
		expect(jobs).toHaveLength(1);
		expect(faux.state.callCount).toBe(2);
	});

	it("returns R errors as error tool results", async () => {
		const result: RToolResult = { ok: false, error: "boom" };
		const { jobs, registration, faux } = setup("unsafe", result);
		const host = await openDurableHost({ provider: faux.provider, tools: [registration.tool], signals: [registration.signal] });
		hosts.push(host);
		await host.submit({ prompt: "run failing R" });
		await expect.poll(() => jobs.length).toBe(1);
		await parked(host, jobs[0]!);
		await host.signal({ taskId: jobs[0]!.taskId, name: registration.signal.name, key: jobs[0]!.callKey, payload: result });
		expect((await host.wait({ timeoutMs: 5000 })).reply).toBe("R finished");
		expect(faux.state.callCount).toBe(2);
	});

	it("resumes an unsafe parked call from DuckDB without notifying R twice", async () => {
		const directory = await mkdtemp(join(tmpdir(), "parked-r-"));
		directories.push(directory);
		const path = join(directory, "session.duckdb");
		const result: RToolResult = { ok: true, value: "persisted" };
		const { jobs, registration, faux } = setup("unsafe", result);
		let host = await openDurableHost({ path, provider: faux.provider, tools: [registration.tool], signals: [registration.signal] });
		hosts.push(host);
		const submitted = await host.submit({ prompt: "run R once" });
		await expect.poll(() => jobs.length).toBe(1);
		const job = jobs[0]!;
		await parked(host, job);
		await host.close();
		const restored = createParkedRTool({
			name: "r_echo", description: "Echo from R", parameters: obj({ text: str() }), replay: "unsafe",
			onJob: (next) => { jobs.push(next); },
		});
		host = await openDurableHost({ path, provider: faux.provider, tools: [restored.tool], signals: [restored.signal] });
		hosts.push(host);
		await parked(host, job);
		expect(jobs).toHaveLength(1);
		await host.signal({ taskId: job.taskId, name: restored.signal.name, key: job.callKey, payload: result });
		expect(await host.wait({ submissionId: submitted.submissionId, timeoutMs: 5000 })).toMatchObject({ status: "done", reply: "R finished" });
		expect(jobs).toHaveLength(1);
		expect(faux.state.callCount).toBe(2);
	});
});
