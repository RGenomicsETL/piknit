import { mkdtemp, readFile, readdir, rm, stat, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createModels, type OAuthCredential } from "@earendil-works/pi-ai";
import { openaiCodexProvider } from "@earendil-works/pi-ai/providers/openai-codex";
import {
  createAuthProvider,
  createFileCredentialStore,
  createPiCliCredentialStore,
  loadPiAuth,
  resolvePiAuthPath,
  type CredentialStore,
} from "../src/auth/codex-auth.js";

const execFile = vi.hoisted(() => vi.fn());
vi.mock("node:child_process", () => ({ execFile }));

const NOW = 1_800_000_000_000;
const oauth = (expires = NOW + 3_600_000): OAuthCredential => ({
  type: "oauth", access: "test-access", refresh: "test-refresh", expires, accountId: "test-account",
});

let directory: string;
let authPath: string;
async function save(entries: unknown) {
  await writeFile(authPath, JSON.stringify(entries));
}

beforeEach(async () => {
  directory = await mkdtemp(join(tmpdir(), "piknit-auth-"));
  authPath = join(directory, "auth.json");
  vi.stubEnv("OPENAI_API_KEY", "");
  execFile.mockReset();
});
afterEach(async () => {
  vi.unstubAllEnvs();
  await rm(directory, { recursive: true, force: true });
});

describe("Pi credential files", () => {
  it("resolves explicit, environment, and default agent directories", () => {
    vi.stubEnv("PI_CODING_AGENT_DIR", directory);
    expect(resolvePiAuthPath()).toBe(authPath);
    expect(resolvePiAuthPath("relative-agent")).toBe(resolve("relative-agent", "auth.json"));
    delete process.env.PI_CODING_AGENT_DIR;
    expect(resolvePiAuthPath()).toBe(join(homedir(), ".pi", "agent", "auth.json"));
  });

  it("loads API-key and OAuth entries including provider metadata", async () => {
    const entries = { openai: { type: "api_key", key: "test-key" }, "openai-codex": oauth() };
    await save(entries);
    expect(await loadPiAuth(authPath)).toEqual(entries);
  });

  it("treats a missing file as an empty credential store", async () => {
    expect(await loadPiAuth(authPath)).toEqual({});
  });

  it("does not expose malformed file contents in errors", async () => {
    await writeFile(authPath, '{"secret-token": broken');
    await expect(loadPiAuth(authPath)).rejects.toThrow("Invalid JSON in Pi auth file");
    await save({ "openai-codex": { ...oauth(), expires: "secret-token" } });
    await expect(loadPiAuth(authPath)).rejects.toThrow("Invalid credentials in Pi auth file");
  });
});

describe("Pi CLI credential store", () => {
  const ready = (provider: string, authType: string, credentials: string) => ({
    stdout: JSON.stringify({ status: "ready", provider, authType, credentials }),
  });

  it("resolves OAuth bearer credentials through Pi", async () => {
    const exec = vi.fn().mockResolvedValue(ready("openai-codex", "oauth", "cli-access"));
    const store = createPiCliCredentialStore({ piBin: "/custom/pi", exec });
    expect(await store.getApiKey("openai-codex")).toBe("cli-access");
    expect(exec).toHaveBeenCalledExactlyOnceWith("/custom/pi", [
      "auth", "check", "--provider", "openai-codex", "--json", "--credentials",
    ]);
  });

  it("requests an explicit minimum OAuth token lifetime", async () => {
    const exec = vi.fn()
      .mockResolvedValueOnce(ready("openai-codex", "oauth", "cli-access"))
      .mockResolvedValueOnce({ stdout: "fresh-access\n" });
    const store = createPiCliCredentialStore({ minExpiry: "10m", exec });
    expect(await store.getApiKey("openai-codex")).toBe("fresh-access");
    expect(exec).toHaveBeenLastCalledWith("pi", [
      "auth", "print-bearer-token", "--provider", "openai-codex", "--min-expiry", "10m",
    ]);
  });

  it("resolves API keys for arbitrary providers without requesting a bearer token", async () => {
    const exec = vi.fn().mockResolvedValue(ready("custom-provider", "api_key", "cli-key"));
    const store = createPiCliCredentialStore({ minExpiry: "5m", exec });
    expect(await store.getApiKey("custom-provider")).toBe("cli-key");
    expect(exec).toHaveBeenCalledOnce();
  });

  it.each([
    ["not_ready", 1, 'No Pi credentials for provider "openai"'],
    ["invalid", 2, 'Invalid Pi credentials for provider "openai"'],
  ])("reports %s status from a nonzero CLI exit without exposing secrets", async (status, code, message) => {
    const exec = vi.fn().mockRejectedValue({
      code,
      stdout: JSON.stringify({ status, provider: "openai", reason: "secret-reason" }),
      stderr: "secret-stderr",
    });
    await expect(createPiCliCredentialStore({ exec }).getApiKey("openai")).rejects.toThrow(message);
  });

  it.each([
    "secret-invalid-json",
    "null",
    JSON.stringify({ status: "ready", provider: "other", credentials: "secret-key" }),
    JSON.stringify({ status: "ready", provider: "openai", credentials: "" }),
    JSON.stringify({ status: "ready", provider: "openai", credentials: { key: "secret-key" } }),
    JSON.stringify({ status: "unknown", provider: "openai", credentials: "secret-key" }),
  ])("rejects malformed CLI output (%#)", async stdout => {
    const exec = vi.fn().mockResolvedValue({ stdout });
    await expect(createPiCliCredentialStore({ exec }).getApiKey("openai"))
      .rejects.toThrow("Invalid response from Pi auth CLI");
  });

  it("reports a missing CLI without exposing subprocess diagnostics", async () => {
    const exec = vi.fn().mockRejectedValue(Object.assign(new Error("secret-command"), { code: "ENOENT" }));
    await expect(createPiCliCredentialStore({ exec }).getApiKey("openai"))
      .rejects.toThrow("Pi auth CLI is unavailable");
  });

  it("sanitizes execution failures and retries on a later request", async () => {
    const exec = vi.fn().mockRejectedValueOnce(new Error("secret-stderr"))
      .mockResolvedValueOnce(ready("openai", "api_key", "cli-key"));
    const store = createPiCliCredentialStore({ exec });
    await expect(store.getApiKey("openai")).rejects.toThrow("Unable to resolve credentials with Pi auth CLI");
    expect(await store.getApiKey("openai")).toBe("cli-key");
  });

  it("uses the CLI by default without reading the auth file or ambient provider credentials", async () => {
    vi.stubEnv("PI_CODING_AGENT_DIR", directory);
    vi.stubEnv("OPENAI_API_KEY", "ambient-key");
    await writeFile(authPath, "invalid JSON");
    execFile.mockImplementation((_file, _args, _options, callback) => {
      callback(null, ready("openai", "api_key", "cli-key").stdout, "");
    });
    expect(await createAuthProvider().getApiKey("openai")).toBe("cli-key");
    expect(execFile).toHaveBeenCalledExactlyOnceWith("pi", [
      "auth", "check", "--provider", "openai", "--json", "--credentials",
    ], { encoding: "utf8" }, expect.any(Function));
  });

  it("adapts an explicit store without consulting files, the CLI, or ambient credentials", async () => {
    vi.stubEnv("OPENAI_API_KEY", "ambient-key");
    await writeFile(authPath, "invalid JSON");
    const store: CredentialStore = { getApiKey: vi.fn().mockResolvedValue("explicit-key") };
    const auth = createAuthProvider({ store, authPath });
    const models = createModels();
    models.setProvider({ ...openaiCodexProvider(), auth: auth.getProviderAuth("openai-codex") });
    expect(await models.getAuth("openai-codex")).toMatchObject({ auth: { apiKey: "explicit-key" } });
    expect(store.getApiKey).toHaveBeenCalledExactlyOnceWith("openai-codex");
    expect(execFile).not.toHaveBeenCalled();
  });
});

describe("Pi file credential store and auth adapter", () => {
  it("returns a stored API key", async () => {
    await save({ openai: { type: "api_key", key: "stored-test-key" } });
    expect(await createAuthProvider({ authPath }).getApiKey("openai")).toBe("stored-test-key");
  });

  it("resolves file credentials independently of ambient environment credentials", async () => {
    vi.stubEnv("OPENAI_API_KEY", "environment-test-key");
    await save({ openai: { type: "api_key", key: "stored-test-key" } });
    expect(await createFileCredentialStore({ authPath }).getApiKey("openai")).toBe("stored-test-key");
  });

  it("returns a valid OAuth token without refresh", async () => {
    await save({ "openai-codex": oauth() });
    const refresh = vi.fn();
    const auth = createAuthProvider({ authPath, refresh, now: () => NOW });
    expect(await auth.getApiKey("openai-codex")).toBe("test-access");
    expect(refresh).not.toHaveBeenCalled();
    expect(execFile).not.toHaveBeenCalled();
  });

  it("refreshes within the five-minute expiry safety buffer", async () => {
    await save({ "openai-codex": oauth(NOW + 60_000) });
    const refresh = vi.fn(async () => ({ ...oauth(), access: "fresh-test-access" }));
    const auth = createAuthProvider({ authPath, refresh, now: () => NOW });
    expect(await auth.getApiKey("openai-codex")).toBe("fresh-test-access");
    expect(refresh).toHaveBeenCalledOnce();
  });

  it("single-flights expired-token refresh and atomically persists private credentials", async () => {
    const original = oauth(NOW - 1);
    await save({ "openai-codex": original, openai: { type: "api_key", key: "other-test-key" } });
    const oldFile = await stat(authPath);
    let release!: () => void;
    const gate = new Promise<void>(done => { release = done; });
    const refresh = vi.fn(async () => {
      await gate;
      return { access: "rotated-access", refresh: "rotated-refresh", expires: NOW + 3_600_000 };
    });
    const auth = createFileCredentialStore({ authPath, refresh, now: () => NOW, persist: true });
    const pending = Array.from({ length: 10 }, () => auth.getApiKey("openai-codex"));
    expect(pending.every(p => p === pending[0])).toBe(true);
    await vi.waitFor(() => expect(refresh).toHaveBeenCalledOnce());
    expect(await loadPiAuth(authPath)).toHaveProperty("openai-codex", original);
    release();
    expect(await Promise.all(pending)).toEqual(Array(10).fill("rotated-access"));
    expect(refresh).toHaveBeenCalledWith("openai-codex", original);
    const stored = await loadPiAuth(authPath);
    expect(stored["openai-codex"]).toEqual({ ...original, access: "rotated-access", refresh: "rotated-refresh", expires: NOW + 3_600_000 });
    expect(stored.openai).toEqual({ type: "api_key", key: "other-test-key" });
    const newFile = await stat(authPath);
    expect(newFile.ino).not.toBe(oldFile.ino);
    expect(newFile.mode & 0o777).toBe(0o600);
    expect(await readdir(directory)).toEqual(["auth.json"]);
    expect(await auth.getApiKey("openai-codex")).toBe("rotated-access");
    expect(refresh).toHaveBeenCalledOnce();
  });

  it("keeps refreshed credentials in memory when persistence is disabled", async () => {
    await save({ "openai-codex": oauth(NOW - 1) });
    const original = await readFile(authPath, "utf8");
    const refresh = vi.fn(async () => ({ ...oauth(), access: "memory-access" }));
    const auth = createFileCredentialStore({ authPath, refresh, now: () => NOW, persist: false });
    expect(await auth.getApiKey("openai-codex")).toBe("memory-access");
    expect(await auth.getApiKey("openai-codex")).toBe("memory-access");
    expect(refresh).toHaveBeenCalledOnce();
    expect(await readFile(authPath, "utf8")).toBe(original);
  });

  it("reports missing providers and missing API keys", async () => {
    await save({ openai: { type: "api_key" } });
    const auth = createFileCredentialStore({ authPath });
    await expect(auth.getApiKey("unknown-provider")).rejects.toThrow('No Pi credentials for provider "unknown-provider"');
    await expect(auth.getApiKey("openai")).rejects.toThrow('No API key for provider "openai"');
  });

  it("rejects API-key commands without executing them", async () => {
    await save({ openai: { type: "api_key", key: "!echo secret-command" } });
    await expect(createAuthProvider({ authPath }).getApiKey("openai")).rejects.toThrow("API-key commands are not supported");
  });

  it("sanitizes refresh errors and allows a later retry", async () => {
    await save({ "openai-codex": oauth(NOW - 1) });
    const refresh = vi.fn().mockRejectedValueOnce(new Error("secret-server-response")).mockResolvedValueOnce(oauth());
    const auth = createAuthProvider({ authPath, refresh, now: () => NOW });
    await expect(auth.getApiKey("openai-codex")).rejects.toThrow('Unable to refresh OAuth credentials for provider "openai-codex"');
    expect(await auth.getApiKey("openai-codex")).toBe("test-access");
    expect(refresh).toHaveBeenCalledTimes(2);
  });

  it("reports missing credentials when no auth file exists", async () => {
    await expect(createAuthProvider({ authPath }).getApiKey("openai-codex"))
      .rejects.toThrow('No Pi credentials for provider "openai-codex"');
  });

  it("preserves refreshes from different providers sharing the file", async () => {
    await save({ first: oauth(NOW - 1), second: oauth(NOW - 1) });
    const refresh = vi.fn(async (provider: string) => ({ ...oauth(), access: `${provider}-access` }));
    const auth = createAuthProvider({ authPath, refresh, now: () => NOW });
    expect(await Promise.all([auth.getApiKey("first"), auth.getApiKey("second")]))
      .toEqual(["first-access", "second-access"]);
    const stored = await loadPiAuth(authPath);
    expect(stored.first).toHaveProperty("access", "first-access");
    expect(stored.second).toHaveProperty("access", "second-access");
  });

  it("reports persistence failure without reusing a rotated refresh token", async () => {
    await save({ "openai-codex": oauth(NOW - 1) });
    const refresh = vi.fn(async () => {
      await writeFile(authPath, "malformed-file");
      return { ...oauth(), access: "rotated-access" };
    });
    const auth = createAuthProvider({ authPath, refresh, now: () => NOW });
    await expect(auth.getApiKey("openai-codex")).rejects.toThrow("Unable to persist refreshed Pi credentials");
    expect(await auth.getApiKey("openai-codex")).toBe("rotated-access");
    expect(refresh).toHaveBeenCalledOnce();
    expect(await readdir(directory)).toEqual(["auth.json"]);
  });

  it("does not persist refresh results that are already expired", async () => {
    await save({ "openai-codex": oauth(NOW - 1) });
    const original = await readFile(authPath, "utf8");
    const refresh = vi.fn(async () => oauth(NOW));
    const auth = createAuthProvider({ authPath, refresh, now: () => NOW });
    await expect(auth.getApiKey("openai-codex")).rejects.toThrow("Unable to refresh OAuth credentials");
    expect(await readFile(authPath, "utf8")).toBe(original);
  });

  it("adapts credentials to the Models auth interface used by Durable", async () => {
    await save({ "openai-codex": oauth() });
    const auth = createAuthProvider({ authPath, now: () => NOW, refresh: vi.fn() });
    const models = createModels();
    models.setProvider({ ...openaiCodexProvider(), auth: auth.getProviderAuth("openai-codex") });
    expect(await models.getAuth("openai-codex")).toMatchObject({ auth: { apiKey: "test-access" } });
  });
});
