import { existsSync } from "node:fs";
import { mkdtemp, readFile, rename, rm, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { DuckDBBlobValue, DuckDBInstance, type DuckDBConnection } from "@duckdb/node-api";
import { DURABLE_HOST_METHODS, openDurableHost, type DurableHostOptions, type HostMethod, type HostMethodParams } from "./durable-host.ts";

/** Resolve a local extension without downloading executable code. */
export function resolveDucknngExtension(explicitPath?: string): string | undefined {
	const configured = explicitPath ?? process.env.PIKNIT_DUCKNNG_EXTENSION;
	if (configured !== undefined) {
		const path = resolve(configured);
		if (!existsSync(path)) throw new Error(`Ducknng extension does not exist: ${path}`);
		return path;
	}
	const paths = [
		resolve("vendor/ducknng/build/release/ducknng.duckdb_extension"),
		resolve("../pi-ducknng/vendor/ducknng/build/release/ducknng.duckdb_extension"),
		resolve(homedir(), "pi-ducknng/vendor/ducknng/build/release/ducknng.duckdb_extension"),
		resolve("../ducknng/build/release/ducknng.duckdb_extension"),
		resolve(homedir(), "ducknng/build/release/ducknng.duckdb_extension"),
	];
	return paths.find((path) => existsSync(path));
}

type SocketResult = { ok: boolean; error: string | null; nng_error: number | null; socket_id: bigint; payload: DuckDBBlobValue | null; url: string | null };
async function socketCall(connection: DuckDBConnection, expression: string, values?: Record<string, string | bigint>): Promise<SocketResult> {
	const reader = await connection.runAndReadAll(`SELECT s.* FROM (SELECT ${expression} AS s)`, values);
	return reader.getRowObjects()[0] as unknown as SocketResult;
}
function checked(result: SocketResult): SocketResult {
	if (!result.ok) throw new Error(result.error ?? "Ducknng socket operation failed");
	return result;
}

async function dispatch(host: Awaited<ReturnType<typeof openDurableHost>>, payload: DuckDBBlobValue): Promise<string> {
	let id: string | number | null = null;
	const error = (code: number, message: string) => JSON.stringify({ jsonrpc: "2.0", id, error: { code, message } });
	let request;
	try {
		request = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(payload.bytes));
	} catch {
		return error(-32700, "Parse error");
	}
	if (!request || Array.isArray(request) || request.jsonrpc !== "2.0" || typeof request.method !== "string" ||
		!(request.id === null || typeof request.id === "string" || (typeof request.id === "number" && Number.isFinite(request.id)))) {
		return error(-32600, "Invalid Request");
	}
	id = request.id;
	if (!(DURABLE_HOST_METHODS as readonly string[]).includes(request.method)) return error(-32601, `Unknown durable host method: ${request.method}`);
	if (request.params !== undefined && (request.params === null || typeof request.params !== "object" || Array.isArray(request.params))) {
		return error(-32602, "params must be an object");
	}
	try {
		const result = await host.dispatch(request.method as HostMethod, (request.params ?? {}) as HostMethodParams[HostMethod]);
		return JSON.stringify({ jsonrpc: "2.0", id, result: result ?? null });
	} catch (cause) {
		return error(cause instanceof TypeError || cause instanceof RangeError ? -32602 : -32000, cause instanceof Error ? cause.message : String(cause));
	}
}

export type DurableEndpointOptions = DurableHostOptions & { listen?: string; locator?: string; extensionPath?: string };

export async function openDurableEndpoint(options: DurableEndpointOptions = {}) {
	const extensionPath = resolveDucknngExtension(options.extensionPath);
	if (!extensionPath) throw new Error("Ducknng extension not found; set PIKNIT_DUCKNNG_EXTENSION or extensionPath");
	const host = await openDurableHost({
		...options,
		storageOptions: { ...options.storageOptions, config: { ...options.storageOptions?.config, allow_unsigned_extensions: "true" } },
	});
	// The transport owns its connection so receive queries cannot share storage transactions.
	let instance: DuckDBInstance | undefined;
	let connection: DuckDBConnection | undefined;
	let socketId: bigint | undefined;
	let directory: string | undefined;
	let url = options.listen ?? "";
	let stopped = false;
	let loop: Promise<void> | undefined;
	let loopError: unknown;
	let closing: Promise<void> | undefined;
	let locatorWritten = false;
	const close = (): Promise<void> => closing ??= (async () => {
		stopped = true;
		try {
			await host.close();
			await loop;
		} finally {
			try {
				if (socketId !== undefined && connection) checked(await socketCall(connection, "ducknng_close_socket($id::UBIGINT)", { id: socketId }));
			} finally {
				connection?.closeSync();
				instance?.closeSync();
				if (directory) await rm(directory, { recursive: true, force: true });
				if (locatorWritten && options.locator) {
					const current = await readFile(options.locator, "utf8").catch(() => undefined);
					if (current === `${url}\n`) await rm(options.locator, { force: true });
				}
			}
		}
		if (loopError) throw loopError;
	})();
	try {
		if (!url) {
			if (options.path && options.path !== ":memory:") url = `ipc://${resolve(dirname(options.path), `${basename(options.path)}.ipc`)}`;
			else {
				directory = await mkdtemp(resolve(tmpdir(), "piknit-durable-"));
				url = `ipc://${resolve(directory, "host.ipc")}`;
			}
		}
		instance = await DuckDBInstance.create(":memory:", { allow_unsigned_extensions: "true" });
		connection = await instance.connect();
		await connection.run(`LOAD '${extensionPath.replaceAll("'", "''")}'`);
		socketId = checked(await socketCall(connection, "ducknng_open_socket('rep')")).socket_id;
		const bound = checked(await socketCall(connection, "ducknng_listen_socket($id::UBIGINT, $url, 16777216::UBIGINT, 0::UBIGINT)", { id: socketId, url }));
		url = bound.url || url;
		const transport = connection;
		const id = socketId;
		loop = (async () => {
			while (!stopped) {
				const received = await socketCall(transport, "ducknng_recv_socket_raw($id::UBIGINT, 25)", { id });
				if (!received.ok) {
					if (received.nng_error === 5) { await delay(1); continue; }
					checked(received);
				}
				const body = await dispatch(host, received.payload!);
				checked(await socketCall(transport, "ducknng_send_socket_raw($id::UBIGINT, encode($body), 1000)", { id, body }));
			}
		})().catch((error: unknown) => { loopError = error; stopped = true; });
		if (options.locator) {
			const staged = `${options.locator}.${process.pid}.tmp`;
			try {
				await writeFile(staged, `${url}\n`, { mode: 0o600 });
				await rename(staged, options.locator);
				locatorWritten = true;
			} finally { await rm(staged, { force: true }); }
		}
		return { host, url, close };
	} catch (error) {
		await close();
		throw error;
	}
}
