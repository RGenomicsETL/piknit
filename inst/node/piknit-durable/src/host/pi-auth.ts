import { execFile } from "node:child_process";
import type { ProviderAuth } from "@earendil-works/pi-ai";

export interface PiAuthOptions {
	piBin?: string;
	/** Minimum OAuth token lifetime in Pi duration syntax (e.g. "5m"). */
	minExpiry?: string;
	exec?: (file: string, args: string[]) => Promise<{ stdout: string }>;
}

const defaultExec: NonNullable<PiAuthOptions["exec"]> = (file, args) =>
	new Promise((resolve, reject) => {
		execFile(file, args, { encoding: "utf8" }, (error, stdout) => {
			if (error) reject(Object.assign(error, { stdout }));
			else resolve({ stdout });
		});
	});

function isRecord(value: unknown): value is Record<string, unknown> {
	return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** Delegate credential resolution and OAuth refresh to the `pi auth` CLI. */
export function createPiAuth(options: PiAuthOptions = {}) {
	const exec = options.exec ?? defaultExec;
	const piBin = options.piBin ?? "pi";

	async function run(args: string[], allowStatusExit = false): Promise<string> {
		try {
			return (await exec(piBin, args)).stdout;
		} catch (error) {
			if (isRecord(error) && error.code === "ENOENT") {
				throw new Error("Pi auth CLI is unavailable");
			}
			if (allowStatusExit && isRecord(error) && (error.code === 1 || error.code === 2) && typeof error.stdout === "string") {
				return error.stdout;
			}
			throw new Error("Unable to resolve credentials with Pi auth CLI");
		}
	}

	async function getApiKey(provider: string): Promise<string> {
		const stdout = await run(["auth", "check", "--provider", provider, "--json", "--credentials"], true);
		let result: unknown;
		try {
			result = JSON.parse(stdout);
		} catch {
			throw new Error("Invalid response from Pi auth CLI");
		}
		if (!isRecord(result) || result.provider !== provider) {
			throw new Error("Invalid response from Pi auth CLI");
		}
		if (result.status === "not_ready") throw new Error(`No Pi credentials for provider "${provider}"`);
		if (result.status === "invalid") throw new Error(`Invalid Pi credentials for provider "${provider}"`);
		if (result.status !== "ready" || typeof result.credentials !== "string" || !result.credentials.trim()) {
			throw new Error("Invalid response from Pi auth CLI");
		}
		if (result.authType === "oauth" && options.minExpiry !== undefined) {
			const token = (await run(["auth", "print-bearer-token", "--provider", provider, "--min-expiry", options.minExpiry])).trim();
			if (!token) throw new Error("Invalid response from Pi auth CLI");
			return token;
		}
		return result.credentials;
	}

	function getProviderAuth(provider: string): ProviderAuth {
		return {
			apiKey: {
				name: "Pi CLI auth",
				resolve: async () => ({ auth: { apiKey: await getApiKey(provider) } }),
			},
		};
	}

	return { getApiKey, getProviderAuth };
}
