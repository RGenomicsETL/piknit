import { readFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { type DuckDBConnection, DuckDBInstance } from "@duckdb/node-api";
import type { Context } from "@earendil-works/chord/context";
import { applyImmutableBatches, type Op } from "@earendil-works/chord/delta";
import type { JsonValue } from "@earendil-works/chord/json";
import {
	type CommitResult,
	type ConversationId,
	type ConversationQuery,
	type ConversationRecord,
	type Cursor,
	type DocumentAddress,
	type DocumentContent,
	type DocumentCreate,
	type DocumentId,
	type DocumentPoint,
	type DocumentQuery,
	type DocumentRecord,
	type EntryId,
	type EntryQuery,
	type EntryRecord,
	type Id,
	type Page,
	type ScanOrder,
	type Seq,
	type Storage,
	StorageRequestError,
	type StorageWrite,
	type StoredDocument,
	type SubmissionId,
	type SubmissionQuery,
	type SubmissionRecord,
	type TaskId,
	type TaskQuery,
	type TaskRecord,
} from "@earendil-works/pi-durable";

type JsonObject = { readonly [key: string]: JsonValue };
type DocumentScope = DocumentAddress["scope"];

const HERE = dirname(fileURLToPath(import.meta.url));
const SCHEMA_SQL_PATH = resolve(HERE, "sql/schema.sql");

type RecordType = "conversation" | "entry" | "task" | "submission" | "document";

type DocumentAction = {
	create?: DocumentCreate;
	content?: DocumentContent;
	retire: boolean;
};

type StoredRevisionRow = {
	seq: number;
	kind: "base" | "delta";
	version: number;
	payload: JsonValue;
};

class RefusalError extends Error {
	readonly reason: Error;
	constructor(reason: Error) {
		super(reason.message, { cause: reason });
		this.reason = reason;
	}
}

function asId<I extends Id<string>>(n: number): I {
	return n as unknown as I;
}

function asSeq(n: number): Seq {
	return n as unknown as Seq;
}

function num(v: unknown): number {
	return typeof v === "bigint" ? Number(v) : Number(v);
}

function optNum(v: unknown): number | undefined {
	if (v === null || v === undefined) return undefined;
	return num(v);
}

function scopeKey(scope: DocumentScope): string {
	switch (scope.kind) {
		case "session":
			return JSON.stringify(["session"]);
		case "conversation":
			return JSON.stringify(["conversation", scope.conversationId]);
		case "task":
			return JSON.stringify(["task", scope.taskId]);
	}
}

function scopeId(scope: DocumentScope): number | null {
	switch (scope.kind) {
		case "session":
			return null;
		case "conversation":
			return scope.conversationId;
		case "task":
			return scope.taskId;
	}
}

function addressKey(address: DocumentAddress): string {
	return JSON.stringify([
		address.kind,
		scopeKey(address.scope),
		address.key === undefined ? ["singleton"] : ["family", address.key],
	]);
}

function recordAddressKey(record: { kind: string; scope: DocumentScope; key?: string }): string {
	return addressKey({ kind: record.kind, scope: record.scope, key: record.key });
}

function isCurrentOnly(record: { scope: DocumentScope; history?: string }): boolean {
	return record.scope.kind !== "conversation" || record.history === "latest";
}

function isAliveAt(record: { createdAt: Seq; retiredAt?: Seq }, at: DocumentPoint): boolean {
	if (at === "current") return record.retiredAt === undefined;
	return record.createdAt <= at && (record.retiredAt === undefined || at < record.retiredAt);
}

function scanStart(
	requested: ScanOrder | undefined,
	cursor: Cursor | undefined,
	fallback: ScanOrder,
): { order: ScanOrder; after: number | undefined } {
	if (requested !== undefined && requested !== "ascending" && requested !== "descending") {
		throw new StorageRequestError(`Invalid scan order: ${String(requested)}`);
	}
	if (cursor === undefined) return { order: requested ?? fallback, after: undefined };
	const { after, order: stored } = cursor;
	if (typeof after !== "number" || !Number.isSafeInteger(after)) {
		throw new StorageRequestError("Invalid storage cursor");
	}
	if (stored !== undefined && stored !== "ascending" && stored !== "descending") {
		throw new StorageRequestError("Invalid storage cursor");
	}
	const order = stored ?? fallback;
	if (requested !== undefined && requested !== order) {
		throw new StorageRequestError(`The cursor continues a ${order} scan; the query asks for ${requested}`);
	}
	return { order, after };
}

function cursorId(cursor: Cursor | undefined): number | undefined {
	const after = cursor?.after;
	if (after === undefined) return undefined;
	if (typeof after !== "number" || !Number.isSafeInteger(after)) {
		throw new StorageRequestError("Invalid storage cursor");
	}
	return after;
}

function makePage<T extends { readonly id: Id<string> }>(
	values: T[],
	limit: number,
	order: ScanOrder = "ascending",
): Page<T, Cursor> {
	const items = values.slice(0, limit);
	if (values.length <= limit) return { items };
	const last = items[items.length - 1];
	if (last === undefined) return { items };
	return { items, next: { after: last.id, order } };
}

function* documentDeltaBatches(
	id: DocumentId,
	version: number,
	revisions: readonly StoredRevisionRow[],
	start: number,
): Generator<readonly Op[]> {
	for (let index = start; index < revisions.length; index++) {
		const revision = revisions[index]!;
		if (revision.kind !== "delta" || revision.version !== version) {
			throw new Error(`Document ${id} crosses a stored version boundary without a base`);
		}
		yield revision.payload as unknown as readonly Op[];
	}
}

export type DucknngStorageOptions = {
	/** Optional DuckDB instance config (e.g. allow_unsigned_extensions for ducknng). */
	config?: Record<string, string>;
};

/**
 * DuckDB-backed implementation of `@earendil-works/pi-durable`'s `Storage` interface.
 *
 * Uses a single DuckDB database (in-memory or file-backed) with serialized access
 * so transactions are strictly isolated and every record is queryable as plain DuckDB tables.
 */
export class DucknngStorage implements Storage {
	private readonly instance: DuckDBInstance;
	private readonly connection: DuckDBConnection;
	private nextId: number;
	private nextSeq: number;
	private closed = false;
	private tail: Promise<void> = Promise.resolve();

	private constructor(instance: DuckDBInstance, connection: DuckDBConnection, nextId: number, nextSeq: number) {
		this.instance = instance;
		this.connection = connection;
		this.nextId = nextId;
		this.nextSeq = nextSeq;
	}

	static async open(path: string = ":memory:", options: DucknngStorageOptions = {}): Promise<DucknngStorage> {
		const instance = await DuckDBInstance.create(path, options.config);
		const connection = await instance.connect();
		try {
			const schemaSql = await readFile(SCHEMA_SQL_PATH, "utf8");
			await connection.run(schemaSql);
			const metaReader = await connection.runAndReadAll(
				"SELECT next_id, next_seq FROM durable_meta WHERE id = 1",
			);
			const [metaRow] = metaReader.getRowObjects();
			let nextId = metaRow ? num(metaRow.next_id) : 2;
			const nextSeq = metaRow ? num(metaRow.next_seq) : 1;

			const maxIdReader = await connection.runAndReadAll("SELECT MAX(id) AS max_id FROM durable_ids");
			const [maxRow] = maxIdReader.getRowObjects();
			const maxStored = optNum(maxRow?.max_id);
			if (maxStored !== undefined && maxStored + 1 > nextId) {
				nextId = maxStored + 1;
				await connection.run("UPDATE durable_meta SET next_id = $next_id WHERE id = 1", { next_id: nextId });
			}
			return new DucknngStorage(instance, connection, nextId, nextSeq);
		} catch (error) {
			connection.closeSync();
			instance.closeSync();
			throw error;
		}
	}

	/** Expose the underlying DuckDB connection for host ducknng methods on the same database. */
	get duckdbConnection(): DuckDBConnection {
		this.assertOpen();
		return this.connection;
	}

	private assertOpen(): void {
		if (this.closed) throw new Error("DucknngStorage is closed");
	}

	private enqueue<T>(fn: () => Promise<T>): Promise<T> {
		const run = this.tail.then(fn, fn);
		this.tail = run.then(
			() => undefined,
			() => undefined,
		);
		return run;
	}

	private async queryRows(sql: string, params?: Record<string, unknown>): Promise<Record<string, unknown>[]> {
		const reader =
			params === undefined
				? await this.connection.runAndReadAll(sql)
				: await this.connection.runAndReadAll(sql, params as never);
		return reader.getRowObjects() as Record<string, unknown>[];
	}

	private async exec(sql: string, params?: Record<string, unknown>): Promise<void> {
		if (params === undefined) {
			await this.connection.run(sql);
		} else {
			await this.connection.run(sql, params as never);
		}
	}

	async commit(
		batches: readonly (readonly StorageWrite[])[],
		receive: (index: number, seq: Seq) => void,
		_context: Context,
	): Promise<CommitResult> {
		return this.enqueue(async () => {
			this.assertOpen();
			const seqs: Seq[] = [];
			let refused: { error: Error } | undefined;
			try {
				for (const writes of batches) {
					const seq = asSeq(this.nextSeq);
					await this.exec("BEGIN TRANSACTION");
					try {
						const resolved = await this.resolveDocumentCopies(writes);
						await this.checkGlobalIds(resolved);
						const actions = this.prepareDocumentActions(resolved);
						await this.checkDocumentActions(actions);
						const maxId = await this.applyBatch(resolved, actions, seq);
						const newNextSeq = seq + 1;
						const newNextId = Math.max(this.nextId, maxId + 1);
						await this.exec("UPDATE durable_meta SET next_id = $next_id, next_seq = $next_seq WHERE id = 1", {
							next_id: newNextId,
							next_seq: newNextSeq,
						});
						await this.exec("COMMIT");
						this.nextSeq = newNextSeq;
						this.nextId = newNextId;
						seqs.push(seq);
					} catch (error) {
						try {
							await this.exec("ROLLBACK");
						} catch {
							// Ignore rollback failure when connection itself failed
						}
						if (error instanceof RefusalError) {
							refused = { error: error.reason };
							break;
						}
						throw error;
					}
				}
			} finally {
				for (const [index, seq] of seqs.entries()) {
					receive(index, seq);
				}
			}
			return refused === undefined
				? { kind: "stored", stored: seqs.length }
				: { kind: "refused", stored: seqs.length, refused: refused.error };
		});
	}

	async mintId<I extends Id<string>>(): Promise<I> {
		return this.enqueue(async () => {
			this.assertOpen();
			if (!Number.isSafeInteger(this.nextId)) {
				throw new Error("ID space is exhausted");
			}
			const minted = this.nextId;
			const updated = minted + 1;
			await this.exec("UPDATE durable_meta SET next_id = $next_id WHERE id = 1", { next_id: updated });
			this.nextId = updated;
			return asId<I>(minted);
		});
	}

	async conversation(id: ConversationId, context: Context): Promise<ConversationRecord | undefined> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const rows = await this.queryRows("SELECT record_json FROM durable_conversations WHERE id = $id", { id });
			const row = rows[0];
			return row ? (JSON.parse(String(row.record_json)) as ConversationRecord) : undefined;
		});
	}

	async scanConversations(
		query: ConversationQuery,
		limit: number,
		cursor: Cursor | undefined,
		context: Context,
	): Promise<Page<ConversationRecord, Cursor>> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const start = scanStart(query.order, cursor, "ascending");
			const where: string[] = [];
			const params: Record<string, unknown> = { lim: limit + 1 };
			if (query.ownerConversationId !== undefined) {
				where.push("owner_conversation_id = $owner_cid");
				params.owner_cid = query.ownerConversationId;
			}
			if (query.ownerTaskId !== undefined) {
				where.push("owner_task_id = $owner_tid");
				params.owner_tid = query.ownerTaskId;
			}
			if (start.after !== undefined) {
				where.push(start.order === "ascending" ? "id > $after" : "id < $after");
				params.after = start.after;
			}
			const whereSql = where.length > 0 ? `WHERE ${where.join(" AND ")}` : "";
			const dir = start.order === "ascending" ? "ASC" : "DESC";
			const rows = await this.queryRows(
				`SELECT record_json FROM durable_conversations ${whereSql} ORDER BY id ${dir} LIMIT $lim`,
				params,
			);
			const values = rows.map((r) => JSON.parse(String(r.record_json)) as ConversationRecord);
			return makePage(values, limit, start.order);
		});
	}

	async entry(
		id: EntryId,
		context: Context,
	): Promise<{ readonly entry: EntryRecord; readonly commitSeq: Seq } | undefined>;
	async entry(
		conversationId: ConversationId,
		id: EntryId,
		context: Context,
	): Promise<{ readonly entry: EntryRecord; readonly commitSeq: Seq } | undefined>;
	async entry(
		idOrConversationId: EntryId | ConversationId,
		idOrContext: EntryId | Context,
		maybeContext?: Context,
	): Promise<{ readonly entry: EntryRecord; readonly commitSeq: Seq } | undefined> {
		const ctx = maybeContext ?? (idOrContext as Context);
		ctx.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			ctx.abortSignal?.throwIfAborted();
			if (maybeContext === undefined) {
				const id = idOrConversationId as EntryId;
				const rows = await this.queryRows(
					"SELECT record_json, commit_seq FROM durable_entries WHERE id = $id",
					{ id },
				);
				const row = rows[0];
				if (!row) return undefined;
				return {
					entry: JSON.parse(String(row.record_json)) as EntryRecord,
					commitSeq: asSeq(num(row.commit_seq)),
				};
			}
			if (typeof idOrContext !== "number") {
				throw new StorageRequestError("Storage.entry() requires an entry ID");
			}
			const conversationId = idOrConversationId as ConversationId;
			const id = idOrContext as EntryId;
			const segments = await this.ancestrySegments(conversationId, id, id);
			for (const seg of segments) {
				if (seg.upper !== undefined && id > seg.upper) continue;
				const rows = await this.queryRows(
					"SELECT record_json, commit_seq FROM durable_entries WHERE conversation_id = $cid AND id = $id",
					{ cid: seg.conversationId, id },
				);
				const row = rows[0];
				if (row) {
					return {
						entry: JSON.parse(String(row.record_json)) as EntryRecord,
						commitSeq: asSeq(num(row.commit_seq)),
					};
				}
			}
			return undefined;
		});
	}

	async findLatestHeadMarker(
		conversationId: ConversationId,
		atOrBeforeEntryId: EntryId | undefined,
		context: Context,
	): Promise<(EntryRecord & { readonly head: EntryId }) | undefined> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const segments = await this.ancestrySegments(conversationId, undefined, atOrBeforeEntryId);
			for (const seg of segments) {
				const where = ["conversation_id = $cid", "head IS NOT NULL"];
				const params: Record<string, unknown> = { cid: seg.conversationId };
				if (seg.upper !== undefined) {
					where.push("id <= $upper");
					params.upper = seg.upper;
				}
				const rows = await this.queryRows(
					`SELECT record_json FROM durable_entries WHERE ${where.join(" AND ")} ORDER BY id DESC LIMIT 1`,
					params,
				);
				const row = rows[0];
				if (row) {
					return JSON.parse(String(row.record_json)) as EntryRecord & { readonly head: EntryId };
				}
			}
			return undefined;
		});
	}

	async scanEntries(
		query: EntryQuery,
		limit: number,
		cursor: Cursor | undefined,
		context: Context,
	): Promise<Page<EntryRecord, Cursor>> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const { order, after } = scanStart(query.order, cursor, "descending");
			let minEntryId: number | undefined = query.minEntryId;
			let maxEntryId: number | undefined = query.maxEntryId;
			if (after !== undefined && order === "descending") {
				maxEntryId = Math.min(maxEntryId ?? after, after - 1);
			}
			if (after !== undefined && order === "ascending") {
				minEntryId = Math.max(minEntryId ?? after, after + 1);
			}
			const segments = await this.ancestrySegments(query.conversationId, minEntryId, maxEntryId);
			const orderedSegments = order === "descending" ? segments : [...segments].reverse();
			const dir = order === "descending" ? "DESC" : "ASC";
			const needed = limit + 1;
			const visible: EntryRecord[] = [];
			for (const seg of orderedSegments) {
				const remaining = needed - visible.length;
				if (remaining <= 0) break;
				const where = ["conversation_id = $cid"];
				const params: Record<string, unknown> = { cid: seg.conversationId, lim: remaining };
				if (minEntryId !== undefined) {
					where.push("id >= $min_id");
					params.min_id = minEntryId;
				}
				if (seg.upper !== undefined) {
					where.push("id <= $max_id");
					params.max_id = seg.upper;
				}
				const rows = await this.queryRows(
					`SELECT record_json FROM durable_entries WHERE ${where.join(" AND ")} ORDER BY id ${dir} LIMIT $lim`,
					params,
				);
				for (const row of rows) {
					visible.push(JSON.parse(String(row.record_json)) as EntryRecord);
				}
			}
			return makePage(visible, limit, order);
		});
	}

	async task(id: TaskId, context: Context): Promise<TaskRecord<JsonValue, JsonValue, JsonValue> | undefined> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const rows = await this.queryRows("SELECT record_json FROM durable_tasks WHERE id = $id", { id });
			const row = rows[0];
			return row ? (JSON.parse(String(row.record_json)) as TaskRecord<JsonValue, JsonValue, JsonValue>) : undefined;
		});
	}

	async scanTasks(
		query: TaskQuery,
		limit: number,
		cursor: Cursor | undefined,
		context: Context,
	): Promise<Page<TaskRecord<JsonValue, JsonValue, JsonValue>, Cursor>> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const start = scanStart(query.order, cursor, "ascending");
			const where: string[] = [];
			const params: Record<string, unknown> = { lim: limit + 1 };
			if (query.status !== undefined) {
				where.push("status = $status");
				params.status = query.status;
			}
			if (query.conversationId !== undefined) {
				where.push("conversation_id = $cid");
				params.cid = query.conversationId;
			}
			if (query.kind !== undefined) {
				where.push("kind = $kind");
				params.kind = query.kind;
			}
			if (query.abortRequested !== undefined) {
				where.push("abort_requested = $abort_req");
				params.abort_req = query.abortRequested;
			}
			if (query.background !== undefined) {
				where.push("background = $bg");
				params.bg = query.background;
			}
			if (start.after !== undefined) {
				where.push(start.order === "ascending" ? "id > $after" : "id < $after");
				params.after = start.after;
			}
			const whereSql = where.length > 0 ? `WHERE ${where.join(" AND ")}` : "";
			const dir = start.order === "ascending" ? "ASC" : "DESC";
			const rows = await this.queryRows(
				`SELECT record_json FROM durable_tasks ${whereSql} ORDER BY id ${dir} LIMIT $lim`,
				params,
			);
			const values = rows.map(
				(r) => JSON.parse(String(r.record_json)) as TaskRecord<JsonValue, JsonValue, JsonValue>,
			);
			return makePage(values, limit, start.order);
		});
	}

	async submission(id: SubmissionId, context: Context): Promise<SubmissionRecord | undefined> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const rows = await this.queryRows("SELECT record_json FROM durable_submissions WHERE id = $id", { id });
			const row = rows[0];
			return row ? (JSON.parse(String(row.record_json)) as SubmissionRecord) : undefined;
		});
	}

	async scanSubmissions(
		query: SubmissionQuery,
		limit: number,
		cursor: Cursor | undefined,
		context: Context,
	): Promise<Page<SubmissionRecord, Cursor>> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const start = scanStart(query.order, cursor, "ascending");
			const where: string[] = [];
			const params: Record<string, unknown> = { lim: limit + 1 };
			if (query.status !== undefined) {
				where.push("status = $status");
				params.status = query.status;
			}
			if (query.conversationId !== undefined) {
				where.push("conversation_id = $cid");
				params.cid = query.conversationId;
			}
			if (start.after !== undefined) {
				where.push(start.order === "ascending" ? "id > $after" : "id < $after");
				params.after = start.after;
			}
			const whereSql = where.length > 0 ? `WHERE ${where.join(" AND ")}` : "";
			const dir = start.order === "ascending" ? "ASC" : "DESC";
			const rows = await this.queryRows(
				`SELECT record_json FROM durable_submissions ${whereSql} ORDER BY id ${dir} LIMIT $lim`,
				params,
			);
			const values = rows.map((r) => JSON.parse(String(r.record_json)) as SubmissionRecord);
			return makePage(values, limit, start.order);
		});
	}

	async submissionByRequest(
		conversationId: ConversationId,
		requestId: string,
		context: Context,
	): Promise<SubmissionRecord | undefined> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const rows = await this.queryRows(
				"SELECT record_json FROM durable_submissions WHERE conversation_id = $cid AND request_id = $req ORDER BY id DESC LIMIT 1",
				{ cid: conversationId, req: requestId },
			);
			const row = rows[0];
			return row ? (JSON.parse(String(row.record_json)) as SubmissionRecord) : undefined;
		});
	}

	async findDocument(
		address: DocumentAddress,
		at: DocumentPoint,
		context: Context,
	): Promise<DocumentRecord | undefined> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const ak = addressKey(address);
			if (at === "current") {
				const rows = await this.queryRows(
					"SELECT record_json FROM durable_documents WHERE address_key = $ak AND retired_at IS NULL LIMIT 1",
					{ ak },
				);
				const row = rows[0];
				return row ? (JSON.parse(String(row.record_json)) as DocumentRecord) : undefined;
			}
			const rows = await this.queryRows(
				"SELECT record_json FROM durable_documents WHERE address_key = $ak AND created_at <= $at AND (retired_at IS NULL OR $at < retired_at) ORDER BY id ASC LIMIT 1",
				{ ak, at },
			);
			const row = rows[0];
			return row ? (JSON.parse(String(row.record_json)) as DocumentRecord) : undefined;
		});
	}

	async document(id: DocumentId, at: DocumentPoint, context: Context): Promise<StoredDocument | undefined> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			return this.materializeDocument(id, at);
		});
	}

	async scanDocuments(
		query: DocumentQuery,
		limit: number,
		cursor: Cursor | undefined,
		context: Context,
	): Promise<Page<DocumentRecord, Cursor>> {
		context.abortSignal?.throwIfAborted();
		return this.enqueue(async () => {
			this.assertOpen();
			context.abortSignal?.throwIfAborted();
			const after = cursorId(cursor);
			const where = ["scope_key = $sk"];
			const params: Record<string, unknown> = { sk: scopeKey(query.scope), lim: limit + 1 };
			if (query.kind !== undefined) {
				where.push("kind = $kind");
				params.kind = query.kind;
			}
			if (query.at === "current") {
				where.push("retired_at IS NULL");
			} else {
				where.push("created_at <= $at AND (retired_at IS NULL OR $at < retired_at)");
				params.at = query.at;
			}
			if (after !== undefined) {
				where.push("id > $after");
				params.after = after;
			}
			const rows = await this.queryRows(
				`SELECT record_json FROM durable_documents WHERE ${where.join(" AND ")} ORDER BY id ASC LIMIT $lim`,
				params,
			);
			const values = rows.map((r) => JSON.parse(String(r.record_json)) as DocumentRecord);
			return makePage(values, limit, "ascending");
		});
	}

	async close(_context: Context): Promise<void> {
		return this.enqueue(async () => {
			if (this.closed) return;
			this.closed = true;
			this.connection.closeSync();
			this.instance.closeSync();
		});
	}

	// ---- Internal helpers (called inside enqueue) ----

	private async ancestrySegments(
		conversationId: ConversationId,
		minEntryId: number | undefined,
		maxEntryId: number | undefined,
	): Promise<Array<{ conversationId: number; upper: number | undefined }>> {
		const segments: Array<{ conversationId: number; upper: number | undefined }> = [];
		let currentId: number = conversationId;
		let upper: number | undefined = maxEntryId;
		while (true) {
			const rows = await this.queryRows(
				"SELECT parent_conversation_id, parent_at FROM durable_conversations WHERE id = $id",
				{ id: currentId },
			);
			const row = rows[0];
			if (!row) {
				throw new StorageRequestError(`Unknown conversation: ${currentId}`);
			}
			segments.push({ conversationId: currentId, upper });
			const parentId = optNum(row.parent_conversation_id);
			const parentAt = optNum(row.parent_at);
			if (parentId === undefined || parentAt === undefined) break;
			upper = upper === undefined ? parentAt : Math.min(upper, parentAt);
			if (minEntryId !== undefined && upper < minEntryId) break;
			currentId = parentId;
		}
		return segments;
	}

	private async materializeDocument(id: DocumentId, at: DocumentPoint): Promise<StoredDocument | undefined> {
		const docRows = await this.queryRows("SELECT record_json FROM durable_documents WHERE id = $id", { id });
		const docRow = docRows[0];
		if (!docRow) return undefined;
		const record = JSON.parse(String(docRow.record_json)) as DocumentRecord;
		if (at !== "current" && isCurrentOnly(record)) {
			throw new StorageRequestError(`Document ${id} does not retain historical content`);
		}
		if (!isAliveAt(record, at)) return undefined;

		const revRows =
			at === "current"
				? await this.queryRows(
						"SELECT seq, rev_kind, version, payload_json FROM durable_document_revisions WHERE document_id = $id ORDER BY seq ASC",
						{ id },
					)
				: await this.queryRows(
						"SELECT seq, rev_kind, version, payload_json FROM durable_document_revisions WHERE document_id = $id AND seq <= $at ORDER BY seq ASC",
						{ id, at },
					);
		const revisions: StoredRevisionRow[] = revRows.map((r) => ({
			seq: num(r.seq),
			kind: String(r.rev_kind) as "base" | "delta",
			version: num(r.version),
			payload: JSON.parse(String(r.payload_json)) as JsonValue,
		}));
		let baseIndex = revisions.length - 1;
		while (baseIndex >= 0 && revisions[baseIndex]!.kind !== "base") baseIndex--;
		const base = revisions[baseIndex];
		if (base?.kind !== "base") {
			throw new Error(`Document ${id} is missing a required base`);
		}
		const value = applyImmutableBatches(
			base.payload as JsonObject,
			documentDeltaBatches(id, base.version, revisions, baseIndex + 1),
		);
		return {
			record,
			version: base.version,
			value,
			deltasSinceBase: revisions.length - baseIndex - 1,
		};
	}

	private async resolveDocumentCopies(writes: readonly StorageWrite[]): Promise<StorageWrite[]> {
		if (!writes.some((w) => w.type === "document.copy")) return [...writes];
		const changedDocumentIds = new Set<number>();
		for (const write of writes) {
			if (write.type === "document.create" || write.type === "document.copy") {
				changedDocumentIds.add(write.record.id);
			} else if (write.type === "document.change" || write.type === "document.retire") {
				changedDocumentIds.add(write.id);
			}
		}
		const resolved: StorageWrite[] = [];
		for (const write of writes) {
			if (write.type !== "document.copy") {
				resolved.push(write);
				continue;
			}
			try {
				if (changedDocumentIds.has(write.source.id)) {
					throw new Error(`Fork source document ${write.source.id} is changed in the copy batch`);
				}
				const stored = await this.materializeDocument(write.source.id, write.source.at);
				if (stored === undefined) {
					throw new Error(`Fork source document ${write.source.id} cannot be read`);
				}
				if (
					stored.record.scope.kind !== "conversation" ||
					write.record.scope.kind !== "conversation" ||
					stored.record.kind !== write.record.kind ||
					stored.record.key !== write.record.key ||
					stored.record.history !== write.record.history ||
					stored.record.fork !== write.record.fork
				) {
					throw new Error(`Fork source document ${write.source.id} does not match the copied record`);
				}
				resolved.push({
					type: "document.create",
					record: write.record,
					content: { kind: "base", version: stored.version, value: stored.value },
				});
			} catch (error) {
				throw new RefusalError(new Error(`Document copy ${write.record.id} was rejected`, { cause: error }));
			}
		}
		return resolved;
	}

	private async checkGlobalIds(writes: readonly StorageWrite[]): Promise<void> {
		const claimed = new Map<number, RecordType>();
		for (const write of writes) {
			if (write.type === "document.change" || write.type === "document.retire") continue;
			const isDoc = write.type === "document.create" || write.type === "document.copy";
			const table: RecordType = isDoc ? "document" : write.type;
			const id = isDoc ? write.record.id : write.value.id;

			const rows = await this.queryRows("SELECT record_type FROM durable_ids WHERE id = $id", { id });
			const existing = rows[0] ? (String(rows[0].record_type) as RecordType) : undefined;
			const earlier = claimed.get(id);

			if (table === "conversation" || table === "entry" || table === "document") {
				if (existing !== undefined) {
					throw new RefusalError(new Error(`ID ${id} already belongs to ${existing}`));
				}
				if (earlier !== undefined) {
					throw new RefusalError(new Error(`ID ${id} is written more than once`));
				}
			} else {
				if (existing !== undefined && existing !== table) {
					throw new RefusalError(new Error(`ID ${id} already belongs to ${existing}`));
				}
				if (earlier !== undefined && earlier !== table) {
					throw new RefusalError(new Error(`ID ${id} is written as two record types`));
				}
			}
			claimed.set(id, table);
		}
	}

	private prepareDocumentActions(writes: readonly StorageWrite[]): Map<DocumentId, DocumentAction> {
		const actions = new Map<DocumentId, DocumentAction>();
		for (const write of writes) {
			if (write.type !== "document.create" && write.type !== "document.change" && write.type !== "document.retire") {
				continue;
			}
			const id = write.type === "document.create" ? write.record.id : write.id;
			let action = actions.get(id);
			if (action === undefined) {
				action = { retire: false };
				actions.set(id, action);
			}
			switch (write.type) {
				case "document.create":
					if (action.create !== undefined || action.content !== undefined) {
						throw new RefusalError(new Error(`Document ${id} has more than one content command`));
					}
					action.create = write.record;
					action.content = write.content;
					break;
				case "document.change":
					if (action.content !== undefined) {
						throw new RefusalError(new Error(`Document ${id} has more than one content command`));
					}
					action.content = write.content;
					break;
				case "document.retire":
					if (action.retire) {
						throw new RefusalError(new Error(`Document ${id} is retired more than once`));
					}
					action.retire = true;
					break;
			}
		}
		return actions;
	}

	private async checkDocumentActions(actions: Map<DocumentId, DocumentAction>): Promise<void> {
		const liveCounts = new Map<string, number>();
		for (const [id, action] of actions) {
			const docRows = await this.queryRows(
				"SELECT address_key, retired_at FROM durable_documents WHERE id = $id",
				{ id },
			);
			const existing = docRows[0];
			if (action.create === undefined && existing === undefined) {
				throw new RefusalError(new Error(`Unknown document: ${id}`));
			}
			if (action.create !== undefined && existing !== undefined) {
				throw new RefusalError(new Error(`Document ${id} already exists`));
			}
			if (existing !== undefined && existing.retired_at !== null && existing.retired_at !== undefined) {
				throw new RefusalError(new Error(`Document ${id} is retired`));
			}
			if (action.content?.kind === "delta") {
				const prevRows = await this.queryRows(
					"SELECT version FROM durable_document_revisions WHERE document_id = $id ORDER BY seq DESC LIMIT 1",
					{ id },
				);
				const prev = prevRows[0];
				if (!prev) {
					throw new RefusalError(new Error(`Document ${id} delta has no base`));
				}
				if (num(prev.version) !== action.content.version) {
					throw new RefusalError(new Error(`Document ${id} version transition requires a base`));
				}
			}
			const key =
				action.create === undefined ? String(existing!.address_key) : recordAddressKey(action.create);
			const currentRows = await this.queryRows(
				"SELECT id FROM durable_documents WHERE address_key = $ak AND retired_at IS NULL LIMIT 1",
				{ ak: key },
			);
			const currentId = currentRows[0] ? num(currentRows[0].id) : undefined;
			let live = liveCounts.get(key);
			if (live === undefined) live = currentId === undefined ? 0 : 1;
			if (action.retire && currentId === id) live--;
			if (action.create !== undefined && !action.retire) live++;
			liveCounts.set(key, live);
		}
		for (const live of liveCounts.values()) {
			if (live > 1) {
				throw new RefusalError(new Error("Document address already has a current incarnation"));
			}
		}
	}

	private async applyBatch(
		writes: readonly StorageWrite[],
		documentActions: Map<DocumentId, DocumentAction>,
		seq: Seq,
	): Promise<number> {
		let maxId = 0;
		for (const write of writes) {
			switch (write.type) {
				case "conversation": {
					const c = write.value;
					maxId = Math.max(maxId, c.id);
					await this.exec("INSERT INTO durable_ids (id, record_type) VALUES ($id, 'conversation')", { id: c.id });
					await this.exec(
						`INSERT INTO durable_conversations (
							id, parent_conversation_id, parent_at, owner_conversation_id, owner_task_id, record_json
						) VALUES ($id, $p_cid, $p_at, $o_cid, $o_tid, $json)`,
						{
							id: c.id,
							p_cid: c.parent?.conversationId ?? null,
							p_at: c.parent?.at ?? null,
							o_cid: c.owner?.conversationId ?? null,
							o_tid: c.owner?.taskId ?? null,
							json: JSON.stringify(c),
						},
					);
					break;
				}
				case "entry": {
					const e = write.value;
					maxId = Math.max(maxId, e.id);
					await this.exec("INSERT INTO durable_ids (id, record_type) VALUES ($id, 'entry')", { id: e.id });
					await this.exec(
						`INSERT INTO durable_entries (id, conversation_id, commit_seq, kind, head, record_json)
						 VALUES ($id, $cid, $seq, $kind, $head, $json)`,
						{
							id: e.id,
							cid: e.conversationId,
							seq,
							kind: e.kind,
							head: e.head ?? null,
							json: JSON.stringify(e),
						},
					);
					break;
				}
				case "task": {
					const t = write.value;
					maxId = Math.max(maxId, t.id);
					await this.exec(
						"INSERT INTO durable_ids (id, record_type) SELECT $id, 'task' WHERE NOT EXISTS (SELECT 1 FROM durable_ids WHERE id = $id)",
						{ id: t.id },
					);
					await this.exec("DELETE FROM durable_tasks WHERE id = $id", { id: t.id });
					await this.exec(
						`INSERT INTO durable_tasks (id, conversation_id, kind, status, abort_requested, background, record_json)
						 VALUES ($id, $cid, $kind, $status, $abort_req, $bg, $json)`,
						{
							id: t.id,
							cid: t.conversationId,
							kind: t.kind,
							status: t.state.status,
							abort_req: t.abortRequested,
							bg: t.background,
							json: JSON.stringify(t),
						},
					);
					break;
				}
				case "submission": {
					const s = write.value;
					maxId = Math.max(maxId, s.id);
					await this.exec(
						"INSERT INTO durable_ids (id, record_type) SELECT $id, 'submission' WHERE NOT EXISTS (SELECT 1 FROM durable_ids WHERE id = $id)",
						{ id: s.id },
					);
					await this.exec("DELETE FROM durable_submissions WHERE id = $id", { id: s.id });
					await this.exec(
						`INSERT INTO durable_submissions (id, conversation_id, status, request_id, record_json)
						 VALUES ($id, $cid, $status, $req, $json)`,
						{
							id: s.id,
							cid: s.conversationId,
							status: s.status,
							req: s.requestId ?? null,
							json: JSON.stringify(s),
						},
					);
					break;
				}
				case "document.copy":
					throw new Error("Prepared document copy was not resolved");
				case "document.create":
				case "document.change":
				case "document.retire":
					break;
			}
		}

		for (const [id, action] of documentActions) {
			if (action.create !== undefined) {
				maxId = Math.max(maxId, id);
				const record: DocumentRecord = {
					...action.create,
					createdAt: seq,
					...(action.retire ? { retiredAt: seq } : {}),
				};
				await this.exec("INSERT INTO durable_ids (id, record_type) VALUES ($id, 'document')", { id });
				await this.exec(
					`INSERT INTO durable_documents (
						id, kind, scope_kind, scope_id, doc_key, address_key, scope_key,
						history, fork, created_at, retired_at, record_json
					) VALUES ($id, $kind, $skind, $sid, $dkey, $ak, $sk, $hist, $fork, $cat, $rat, $json)`,
					{
						id,
						kind: record.kind,
						skind: record.scope.kind,
						sid: scopeId(record.scope),
						dkey: record.key ?? null,
						ak: recordAddressKey(record),
						sk: scopeKey(record.scope),
						hist: record.history ?? null,
						fork: record.fork ?? null,
						cat: seq,
						rat: action.retire ? seq : null,
						json: JSON.stringify(record),
					},
				);
				if (!(action.retire && isCurrentOnly(record)) && action.content !== undefined) {
					const payload = action.content.kind === "base" ? action.content.value : action.content.ops;
					await this.exec(
						`INSERT INTO durable_document_revisions (document_id, seq, rev_kind, version, payload_json)
						 VALUES ($id, $seq, $rkind, $ver, $payload)`,
						{
							id,
							seq,
							rkind: action.content.kind,
							ver: action.content.version,
							payload: JSON.stringify(payload),
						},
					);
				}
			} else {
				const docRows = await this.queryRows("SELECT record_json FROM durable_documents WHERE id = $id", { id });
				const existing = JSON.parse(String(docRows[0]!.record_json)) as DocumentRecord;
				if (action.content !== undefined) {
					if (action.content.kind === "base" && isCurrentOnly(existing)) {
						await this.exec("DELETE FROM durable_document_revisions WHERE document_id = $id", { id });
					}
					const payload = action.content.kind === "base" ? action.content.value : action.content.ops;
					await this.exec(
						`INSERT INTO durable_document_revisions (document_id, seq, rev_kind, version, payload_json)
						 VALUES ($id, $seq, $rkind, $ver, $payload)`,
						{
							id,
							seq,
							rkind: action.content.kind,
							ver: action.content.version,
							payload: JSON.stringify(payload),
						},
					);
				}
				if (action.retire) {
					const updated: DocumentRecord = { ...existing, retiredAt: seq };
					await this.exec(
						"UPDATE durable_documents SET retired_at = $rat, record_json = $json WHERE id = $id",
						{ id, rat: seq, json: JSON.stringify(updated) },
					);
					if (isCurrentOnly(updated)) {
						await this.exec("DELETE FROM durable_document_revisions WHERE document_id = $id", { id });
					}
				}
			}
		}
		return maxId;
	}
}

export async function openDucknngStorage(
	path: string = ":memory:",
	options: DucknngStorageOptions = {},
): Promise<DucknngStorage> {
	return DucknngStorage.open(path, options);
}
