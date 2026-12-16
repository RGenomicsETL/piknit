import { execFile } from "node:child_process";
import { randomUUID } from "node:crypto";
import { readFile, rename, rm, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import {
  type Credential,
  type OAuthCredential,
  type OAuthCredentials,
  type ProviderAuth,
} from "@earendil-works/pi-ai";
import { builtinProviders } from "@earendil-works/pi-ai/providers/all";

export type PiAuth = Record<string, Credential>;
export type RefreshOAuth = (
  provider: string,
  credential: OAuthCredential,
) => Promise<OAuthCredentials>;

/** Resolves a provider's usable API key or OAuth bearer token. */
export interface CredentialStore {
  getApiKey(provider: string): Promise<string>;
}

export interface PiCliCredentialStoreOptions {
  piBin?: string;
  /** Minimum OAuth token lifetime, in Pi duration syntax (for example, "5m"). */
  minExpiry?: string;
  exec?: (file: string, args: string[]) => Promise<{ stdout: string }>;
}

export interface FileCredentialStoreOptions {
  authPath?: string;
  refresh?: RefreshOAuth;
  now?: () => number;
  /** Persist rotated tokens to auth.json. Defaults to true. */
  persist?: boolean;
}

export interface AuthProviderOptions extends FileCredentialStoreOptions {
  store?: CredentialStore;
}

const EXPIRY_BUFFER_MS = 5 * 60 * 1000;
const execPi: NonNullable<PiCliCredentialStoreOptions["exec"]> = (file, args) =>
  new Promise((resolve, reject) => {
    execFile(file, args, { encoding: "utf8" }, (error, stdout) => {
      if (error) reject(Object.assign(error, { stdout }));
      else resolve({ stdout });
    });
  });

/** Pi owns credential resolution, locking, and OAuth refresh. */
export function createPiCliCredentialStore(options: PiCliCredentialStoreOptions = {}): CredentialStore {
  const exec = options.exec ?? execPi;
  const piBin = options.piBin ?? "pi";

  async function run(args: string[], check = false): Promise<string> {
    try {
      return (await exec(piBin, args)).stdout;
    } catch (error) {
      // `auth check` returns structured status on stdout even for exit codes 1 and 2.
      if (isRecord(error) && error.code === "ENOENT") throw new Error("Pi auth CLI is unavailable");
      if (check && isRecord(error) && (error.code === 1 || error.code === 2) && typeof error.stdout === "string") {
        return error.stdout;
      }
      throw new Error("Unable to resolve credentials with Pi auth CLI");
    }
  }

  return {
    async getApiKey(provider) {
      const stdout = await run(["auth", "check", "--provider", provider, "--json", "--credentials"], true);
      let result: unknown;
      try {
        result = JSON.parse(stdout);
      } catch {
        throw new Error("Invalid response from Pi auth CLI");
      }
      if (!isRecord(result) || result.provider !== provider) throw new Error("Invalid response from Pi auth CLI");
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
    },
  };
}

export function resolvePiAuthPath(agentDir?: string): string {
  return resolve(agentDir ?? process.env.PI_CODING_AGENT_DIR ?? join(homedir(), ".pi", "agent"), "auth.json");
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isCredential(value: unknown): value is Credential {
  if (!isRecord(value)) return false;
  if (value.type === "api_key") {
    return (value.key === undefined || typeof value.key === "string") &&
      (value.env === undefined || (isRecord(value.env) && Object.values(value.env).every(v => typeof v === "string")));
  }
  return value.type === "oauth" && typeof value.access === "string" && value.access.length > 0 &&
    typeof value.refresh === "string" && value.refresh.length > 0 &&
    typeof value.expires === "number" && Number.isFinite(value.expires);
}

/** Read credentials without executing API-key commands or including secrets in errors. */
export async function loadPiAuth(path = resolvePiAuthPath()): Promise<PiAuth> {
  let text: string;
  try {
    text = await readFile(path, "utf8");
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return {};
    throw new Error("Unable to read Pi auth file");
  }
  let value: unknown;
  try {
    value = JSON.parse(text);
  } catch {
    throw new Error("Invalid JSON in Pi auth file");
  }
  if (!isRecord(value) || !Object.values(value).every(isCredential)) {
    throw new Error("Invalid credentials in Pi auth file");
  }
  return value as PiAuth;
}

async function persistCredential(path: string, provider: string, credential: Credential): Promise<void> {
  const temporary = join(dirname(path), `.auth-${randomUUID()}.tmp`);
  try {
    const entries = await loadPiAuth(path);
    Object.defineProperty(entries, provider, { value: credential, enumerable: true, configurable: true, writable: true });
    await writeFile(temporary, `${JSON.stringify(entries, null, 2)}\n`, { flag: "wx", mode: 0o600 });
    await rename(temporary, path);
  } catch {
    throw new Error("Unable to persist refreshed Pi credentials");
  } finally {
    await rm(temporary, { force: true }).catch(() => undefined);
  }
}

/** One store owns its in-memory credentials and single-flight refreshes. */
export function createFileCredentialStore(options: FileCredentialStoreOptions = {}): CredentialStore {
  const path = options.authPath ?? resolvePiAuthPath();
  const now = options.now ?? Date.now;
  const persist = options.persist ?? true;
  let entries: Promise<PiAuth> | undefined;
  let providers: ReturnType<typeof builtinProviders> | undefined;
  const getProvider = (id: string) => (providers ??= builtinProviders()).find(p => p.id === id);
  const flights = new Map<string, Promise<string>>();
  // Serialize file read/merge/rename across providers within this resolver.
  let writes: Promise<void> = Promise.resolve();

  const refresh: RefreshOAuth = options.refresh ?? (async (provider, credential) => {
    const oauth = getProvider(provider)?.auth.oauth;
    if (!oauth) throw new Error("OAuth refresh is unavailable");
    return oauth.refresh(credential, new AbortController().signal);
  });

  async function resolveApiKey(provider: string): Promise<string> {
    const auth = await (entries ??= loadPiAuth(path));
    const credential = Object.hasOwn(auth, provider) ? auth[provider] : undefined;
    if (!credential) throw new Error(`No Pi credentials for provider "${provider}"`);
    if (credential.type === "api_key") {
      if (!credential.key) throw new Error(`No API key for provider "${provider}"`);
      if (credential.key.startsWith("!")) throw new Error("API-key commands are not supported");
      return credential.key;
    }
    if (credential.expires > now() + EXPIRY_BUFFER_MS) return credential.access;

    let updated: OAuthCredential;
    try {
      updated = { ...credential, ...await refresh(provider, { ...credential }), type: "oauth" };
      if (!isCredential(updated) || updated.expires <= now()) throw new Error();
    } catch {
      throw new Error(`Unable to refresh OAuth credentials for provider "${provider}"`);
    }
    // Retain a rotated token even if persistence fails; retrying the old token is unsafe.
    auth[provider] = updated;
    if (persist) {
      const write = writes.then(() => persistCredential(path, provider, updated));
      writes = write.catch(() => undefined);
      await write;
    }
    return updated.access;
  }

  function getApiKey(provider: string): Promise<string> {
    const existing = flights.get(provider);
    if (existing) return existing;
    const pending = resolveApiKey(provider).finally(() => flights.delete(provider));
    flights.set(provider, pending);
    return pending;
  }

  return { getApiKey };
}

/** Adapt explicit store effects to the Models auth interface used by Harness.open. */
export function createAuthProvider(options: AuthProviderOptions = {}) {
  const store = options.store ?? (options.authPath !== undefined
    ? createFileCredentialStore(options)
    : createPiCliCredentialStore());
  const getApiKey = (provider: string) => store.getApiKey(provider);

  /** Use as a provider's `auth` in the Models collection passed to Harness.open. */
  function getProviderAuth(provider: string): ProviderAuth {
    return {
      apiKey: {
        name: "Pi credentials",
        resolve: async () => ({ auth: { apiKey: await getApiKey(provider) } }),
      },
    };
  }

  return { getApiKey, getProviderAuth };
}
