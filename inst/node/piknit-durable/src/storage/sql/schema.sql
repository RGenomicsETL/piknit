-- DuckDB schema for @earendil-works/pi-durable Storage (DucknngStorage)

CREATE TABLE IF NOT EXISTS durable_meta (
  id INTEGER PRIMARY KEY,
  next_id BIGINT NOT NULL,
  next_seq BIGINT NOT NULL
);

INSERT INTO durable_meta (id, next_id, next_seq)
SELECT 1, 2, 1
WHERE NOT EXISTS (SELECT 1 FROM durable_meta WHERE id = 1);

CREATE TABLE IF NOT EXISTS durable_ids (
  id BIGINT PRIMARY KEY,
  record_type VARCHAR NOT NULL
);

CREATE TABLE IF NOT EXISTS durable_conversations (
  id BIGINT PRIMARY KEY,
  parent_conversation_id BIGINT,
  parent_at BIGINT,
  owner_conversation_id BIGINT,
  owner_task_id BIGINT,
  record_json VARCHAR NOT NULL
);

CREATE TABLE IF NOT EXISTS durable_entries (
  id BIGINT PRIMARY KEY,
  conversation_id BIGINT NOT NULL,
  commit_seq BIGINT NOT NULL,
  kind VARCHAR NOT NULL,
  head BIGINT,
  record_json VARCHAR NOT NULL
);

CREATE TABLE IF NOT EXISTS durable_tasks (
  id BIGINT PRIMARY KEY,
  conversation_id BIGINT NOT NULL,
  kind VARCHAR NOT NULL,
  status VARCHAR NOT NULL,
  abort_requested BOOLEAN NOT NULL,
  background BOOLEAN NOT NULL,
  record_json VARCHAR NOT NULL
);

CREATE TABLE IF NOT EXISTS durable_submissions (
  id BIGINT PRIMARY KEY,
  conversation_id BIGINT NOT NULL,
  status VARCHAR NOT NULL,
  request_id VARCHAR,
  record_json VARCHAR NOT NULL
);

CREATE TABLE IF NOT EXISTS durable_documents (
  id BIGINT PRIMARY KEY,
  kind VARCHAR NOT NULL,
  scope_kind VARCHAR NOT NULL,
  scope_id BIGINT,
  doc_key VARCHAR,
  address_key VARCHAR NOT NULL,
  scope_key VARCHAR NOT NULL,
  history VARCHAR,
  fork VARCHAR,
  created_at BIGINT NOT NULL,
  retired_at BIGINT,
  record_json VARCHAR NOT NULL
);

CREATE TABLE IF NOT EXISTS durable_document_revisions (
  document_id BIGINT NOT NULL,
  seq BIGINT NOT NULL,
  rev_kind VARCHAR NOT NULL,
  version INTEGER NOT NULL,
  payload_json VARCHAR NOT NULL,
  PRIMARY KEY (document_id, seq)
);
