import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DuckDBBlobValue, DuckDBInstance, type DuckDBConnection } from "@duckdb/node-api";
import { fauxAssistantMessage, fauxProvider } from "@earendil-works/pi-ai/providers/faux";
import { describe, expect, it } from "vitest";
import { openDurableEndpoint, resolveDucknngExtension } from "../src/host/ducknng-endpoint.ts";

const extensionPath = resolveDucknngExtension();

describe.skipIf(!extensionPath)("Ducknng durable endpoint", () => {
	it("serves JSON-RPC submit, wait, replay, entries, usage and errors, then releases the listener", async () => {
		const directory = await mkdtemp(join(tmpdir(), "durable-endpoint-test-"));
		const faux = fauxProvider();
		faux.setResponses([fauxAssistantMessage("Hello over NNG")]);
		const locator = join(directory, "host.url");
		const path = join(directory, "session.duckdb");
		let endpoint: Awaited<ReturnType<typeof openDurableEndpoint>> | undefined;
		let instance: DuckDBInstance | undefined;
		let connection: DuckDBConnection | undefined;
		try {
			endpoint = await openDurableEndpoint({ path, locator, extensionPath, provider: faux.provider });
			expect(endpoint.url).toBe(`ipc://${path}.ipc`);
			expect(await readFile(locator, "utf8")).toBe(`${endpoint.url}\n`);
			instance = await DuckDBInstance.create(":memory:", { allow_unsigned_extensions: "true" });
			connection = await instance.connect();
			await connection.run(`LOAD '${extensionPath!.replaceAll("'", "''")}'`);
			let sequence = 0;
			const raw = async (body: string) => {
				const rows = (await connection!.runAndReadAll(
					"SELECT * FROM ducknng_request($url, encode($body), 10000, 0::UBIGINT)",
					{ url: endpoint!.url, body },
				)).getRowObjects();
				expect(rows[0]?.ok, String(rows[0]?.error)).toBe(true);
				return JSON.parse(new TextDecoder().decode((rows[0]!.payload as DuckDBBlobValue).bytes));
			};
			const rpc = async (method: string, params = {}) => {
				const id = ++sequence;
				const response = await raw(JSON.stringify({ jsonrpc: "2.0", id, method, params }));
				expect(response.jsonrpc).toBe("2.0");
				expect(response.id).toBe(id);
				return response;
			};
			const submitted = await rpc("submit", { prompt: "Hello", requestId: "same-turn" });
			expect(submitted.error).toBeUndefined();
			const submissionId = submitted.result.submissionId;
			const answer = await rpc("wait", { submissionId, timeoutMs: 5000 });
			expect(answer.result).toMatchObject({ status: "done", reply: "Hello over NNG", submissionId });
			const replay = await rpc("submit", { prompt: "retry", requestId: "same-turn" });
			expect(replay.result.submissionId).toBe(submissionId);
			expect(faux.state.callCount).toBe(1);
			const entries = await rpc("entries");
			expect(entries.result.items.filter((entry: { kind: string }) => entry.kind === "pi.user")).toHaveLength(1);
			expect(entries.result.items.some((entry: { kind: string }) => entry.kind === "pi.assistant")).toBe(true);
			const usage = await rpc("usage");
			expect(Object.keys(usage.result.models)).toHaveLength(1);
			expect((await rpc("usage", { conversationId: answer.result.conversationId })).result).toEqual(answer.result.usage);
			expect((await rpc("close")).error).toMatchObject({ code: -32601, message: "Unknown durable host method: close" });
			expect((await raw("{")).error.code).toBe(-32700);
			expect((await raw("{}")).error.code).toBe(-32600);
			expect((await rpc("entries", [])).error.code).toBe(-32602);
			expect((await rpc("submit", {})).error.code).toBe(-32602);
			expect((await rpc("usage")).error).toBeUndefined();
			await endpoint.close();
			await endpoint.close();
			await expect(stat(locator)).rejects.toMatchObject({ code: "ENOENT" });
			await expect(endpoint.host.submit({ prompt: "closed" })).rejects.toThrow("closed");
			endpoint = await openDurableEndpoint({ path, extensionPath, provider: faux.provider });
			expect((await rpc("submit", { prompt: "persisted retry", requestId: "same-turn" })).result.submissionId).toBe(submissionId);
			expect(faux.state.callCount).toBe(1);
		} finally {
			await endpoint?.close();
			connection?.closeSync();
			instance?.closeSync();
			await rm(directory, { recursive: true, force: true });
		}
	}, 30000);

	it("uses a temporary IPC listener for an in-memory host", async () => {
		const endpoint = await openDurableEndpoint({ extensionPath });
		const socket = endpoint.url.slice("ipc://".length);
		expect(endpoint.url.startsWith("ipc://")).toBe(true);
		await endpoint.close();
		await expect(stat(socket)).rejects.toMatchObject({ code: "ENOENT" });
	});
});
