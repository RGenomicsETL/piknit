import { describe, expect, it, vi } from "vitest";
import { createPiAuth } from "../src/host/pi-auth.ts";

const ready = (provider: string, authType: "api_key" | "oauth", credentials: string) => ({
	stdout: `${JSON.stringify({ status: "ready", provider, authType, credentials })}\n`,
});

describe("createPiAuth", () => {
	it("resolves API keys and OAuth tokens through pi auth check", async () => {
		const exec = vi.fn().mockResolvedValueOnce(ready("openai", "api_key", "sk-test"))
			.mockResolvedValueOnce(ready("openai-codex", "oauth", "oauth-tok"));
		const auth = createPiAuth({ exec });

		expect(await auth.getApiKey("openai")).toBe("sk-test");
		expect(await auth.getApiKey("openai-codex")).toBe("oauth-tok");
		expect(exec).toHaveBeenNthCalledWith(1, "pi", ["auth", "check", "--provider", "openai", "--json", "--credentials"]);
	});

	it("requests a refreshed bearer token when minExpiry is set for OAuth", async () => {
		const exec = vi.fn()
			.mockResolvedValueOnce(ready("openai-codex", "oauth", "stale"))
			.mockResolvedValueOnce({ stdout: "fresh-bearer\n" });
		const auth = createPiAuth({ exec, minExpiry: "10m" });

		expect(await auth.getApiKey("openai-codex")).toBe("fresh-bearer");
		expect(exec).toHaveBeenNthCalledWith(2, "pi", [
			"auth", "print-bearer-token", "--provider", "openai-codex", "--min-expiry", "10m",
		]);
	});

	it("surfaces not_ready, invalid, and missing CLI errors without leaking stderr", async () => {
		const notReady = vi.fn().mockRejectedValue(
			Object.assign(new Error("exit 1"), { code: 1, stdout: JSON.stringify({ status: "not_ready", provider: "openai" }) }),
		);
		await expect(createPiAuth({ exec: notReady }).getApiKey("openai")).rejects.toThrow("No Pi credentials");

		const invalid = vi.fn().mockRejectedValue(
			Object.assign(new Error("exit 2"), { code: 2, stdout: JSON.stringify({ status: "invalid", provider: "openai" }) }),
		);
		await expect(createPiAuth({ exec: invalid }).getApiKey("openai")).rejects.toThrow("Invalid Pi credentials");

		const missing = vi.fn().mockRejectedValue(Object.assign(new Error("secret"), { code: "ENOENT" }));
		await expect(createPiAuth({ exec: missing }).getApiKey("openai")).rejects.toThrow("Pi auth CLI is unavailable");
	});

	it("adapts to pi-ai ProviderAuth", async () => {
		const exec = vi.fn().mockResolvedValue(ready("openai-codex", "oauth", "tok-123"));
		const providerAuth = createPiAuth({ exec }).getProviderAuth("openai-codex");
		expect(await providerAuth.apiKey?.resolve({ ctx: {}, signal: new AbortController().signal } as never))
			.toEqual({ auth: { apiKey: "tok-123" } });
	});
});
