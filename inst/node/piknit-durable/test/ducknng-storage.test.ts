import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { BACKGROUND_CONTEXT, type Context } from "@earendil-works/chord/context";
import {
	type CommitResult,
	type ConversationId,
	type ConversationQuery,
	type Cursor,
	type DocumentAddress,
	type DocumentId,
	type DocumentPoint,
	type DocumentQuery,
	type EntryId,
	type EntryQuery,
	type Id,
	ROOT_CONVERSATION_ID,
	type Seq,
	type Storage,
	type StorageWrite,
	type SubmissionId,
	type SubmissionQuery,
	type TaskId,
	type TaskQuery,
} from "@earendil-works/pi-durable";
import { commitWrites, registerStorageConformance } from "@earendil-works/pi-durable/testing";
import { afterEach, describe, expect, it } from "vitest";
import { type DucknngStorage, openDucknngStorage } from "../src/index.ts";

class ReopeningDucknngStorage implements Storage {
	private current: DucknngStorage;
	private readonly path: string;
	private closed = false;

	constructor(current: DucknngStorage, path: string) {
		this.current = current;
		this.path = path;
	}

	private async reopen(): Promise<void> {
		if (this.closed) return;
		await this.current.close(BACKGROUND_CONTEXT);
		this.current = await openDucknngStorage(this.path);
	}

	async commit(
		batches: readonly (readonly StorageWrite[])[],
		receive: (index: number, seq: Seq) => void,
		context: Context,
	): Promise<CommitResult> {
		const res = await this.current.commit(batches, receive, context);
		await this.reopen();
		return res;
	}
	mintId<I extends Id<string>>() {
		return this.current.mintId<I>();
	}
	conversation(id: ConversationId, context: Context) {
		return this.current.conversation(id, context);
	}
	scanConversations(query: ConversationQuery, limit: number, cursor: Cursor | undefined, context: Context) {
		return this.current.scanConversations(query, limit, cursor, context);
	}
	entry(id: EntryId, context: Context): ReturnType<Storage["entry"]>;
	entry(conversationId: ConversationId, id: EntryId, context: Context): ReturnType<Storage["entry"]>;
	entry(a: EntryId | ConversationId, b: EntryId | Context, c?: Context) {
		return c === undefined
			? this.current.entry(a as EntryId, b as Context)
			: this.current.entry(a as ConversationId, b as EntryId, c);
	}
	findLatestHeadMarker(conversationId: ConversationId, atOrBeforeEntryId: EntryId | undefined, context: Context) {
		return this.current.findLatestHeadMarker(conversationId, atOrBeforeEntryId, context);
	}
	scanEntries(query: EntryQuery, limit: number, cursor: Cursor | undefined, context: Context) {
		return this.current.scanEntries(query, limit, cursor, context);
	}
	task(id: TaskId, context: Context) {
		return this.current.task(id, context);
	}
	scanTasks(query: TaskQuery, limit: number, cursor: Cursor | undefined, context: Context) {
		return this.current.scanTasks(query, limit, cursor, context);
	}
	submission(id: SubmissionId, context: Context) {
		return this.current.submission(id, context);
	}
	scanSubmissions(query: SubmissionQuery, limit: number, cursor: Cursor | undefined, context: Context) {
		return this.current.scanSubmissions(query, limit, cursor, context);
	}
	submissionByRequest(conversationId: ConversationId, requestId: string, context: Context) {
		return this.current.submissionByRequest(conversationId, requestId, context);
	}
	findDocument(address: DocumentAddress, at: DocumentPoint, context: Context) {
		return this.current.findDocument(address, at, context);
	}
	document(id: DocumentId, at: DocumentPoint, context: Context) {
		return this.current.document(id, at, context);
	}
	scanDocuments(query: DocumentQuery, limit: number, cursor: Cursor | undefined, context: Context) {
		return this.current.scanDocuments(query, limit, cursor, context);
	}
	async close(context: Context) {
		this.closed = true;
		await this.current.close(context);
	}
}

const tempDirs = new Set<string>();
const openStorages = new Set<Storage>();

afterEach(async () => {
	for (const s of openStorages) {
		await s.close(BACKGROUND_CONTEXT).catch(() => undefined);
	}
	openStorages.clear();
	for (const d of tempDirs) {
		await rm(d, { recursive: true, force: true });
	}
	tempDirs.clear();
});

async function createTempDbPath(): Promise<string> {
	const dir = await mkdtemp(join(tmpdir(), "piknit-durable-"));
	tempDirs.add(dir);
	return join(dir, "durable.duckdb");
}

registerStorageConformance({ describe, expect, it }, "DucknngStorage (:memory:)", async (use) => {
	const storage = await openDucknngStorage(":memory:");
	openStorages.add(storage);
	await use(storage);
});

registerStorageConformance({ describe, expect, it }, "DucknngStorage (file-backed)", async (use) => {
	const path = await createTempDbPath();
	const storage = await openDucknngStorage(path);
	openStorages.add(storage);
	await use(storage);
});

registerStorageConformance({ describe, expect, it }, "DucknngStorage (reopen after every commit)", async (use) => {
	const path = await createTempDbPath();
	const inner = await openDucknngStorage(path);
	const storage = new ReopeningDucknngStorage(inner, path);
	openStorages.add(storage);
	await use(storage);
});

describe("DucknngStorage persistence across reopen", () => {
	it("preserves conversations, entries, and monotonic mintId across close and reopen", async () => {
		const path = await createTempDbPath();
		const s1: DucknngStorage = await openDucknngStorage(path);
		openStorages.add(s1);

		const mintedBefore = await s1.mintId<ConversationId>();
		await commitWrites(
			s1,
			[
				{ type: "conversation", value: { id: ROOT_CONVERSATION_ID } },
				{
					type: "entry",
					value: {
						id: mintedBefore as unknown as never,
						conversationId: ROOT_CONVERSATION_ID,
						kind: "user",
						data: { text: "hello durable" },
					},
				},
			],
			BACKGROUND_CONTEXT,
		);
		const unstoredMint = await s1.mintId<ConversationId>();
		await s1.close(BACKGROUND_CONTEXT);
		openStorages.delete(s1);

		const s2 = await openDucknngStorage(path);
		openStorages.add(s2);

		const root = await s2.conversation(ROOT_CONVERSATION_ID, BACKGROUND_CONTEXT);
		expect(root).toEqual({ id: ROOT_CONVERSATION_ID });

		const nextMint = await s2.mintId<ConversationId>();
		expect(nextMint).toBeGreaterThan(unstoredMint);

		// Verify records are directly queryable as plain DuckDB tables
		const reader = await s2.duckdbConnection.runAndReadAll(
			"SELECT kind, record_json FROM durable_entries WHERE conversation_id = 1",
		);
		const rows = reader.getRowObjects();
		expect(rows).toHaveLength(1);
		expect(rows[0]?.kind).toBe("user");
	});
});
