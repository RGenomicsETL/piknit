# Durable Knitting with DuckDB and pi-durable

## Why durable for literate rendering

A non-durable agent turn re-runs from scratch every time a document is
re-knitted. If chunk 8 of a 10-chunk report fails, chunks 1–7 pay for
new model calls on the next render.

`piknit`’s durable architecture pairs `@earendil-works/pi-durable` with
a DuckDB-backed `Storage` (`DucknngStorage` in
`inst/node/piknit-durable/`) and a thin R client
(`pi_agent(backend = "durable")`):

- **Idempotent chunks**: each chunk derives a deterministic `requestId`
  from `(document, label, prompt, model)`. Re-submitting after a crash
  returns the stored submission instead of invoking the model again.
- **Explicit tool replay**: R tools declare `replay = "safe"` or
  `"unsafe"` so side-effecting tools are never blindly re-executed on
  recovery.
- **Plain DuckDB tables**: conversations, entries, tasks, submissions,
  and documents live in standard DuckDB tables (`durable_conversations`,
  `durable_entries`, `durable_tasks`, `durable_submissions`,
  `durable_documents`, `durable_document_revisions`) — directly
  queryable as R data frames without SQLite or `ATTACH`.
- **Auth owned by Pi**: credential resolution and OAuth refresh delegate
  to `pi auth` (`createPiAuth()`), never competing with Pi over
  `~/.pi/agent/auth.json`.

## Deterministic chunk request IDs

[`pi_durable_request_id()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_request_id.md)
hashes `(document, label, prompt, model)` so identical chunks map to the
same idempotency key while any change invalidates it:

``` r

id1 <- pi_durable_request_id("analysis.Rmd", "qc-summary", "Summarize QC metrics", model = "gpt-5.6-sol")
id2 <- pi_durable_request_id("analysis.Rmd", "qc-summary", "Summarize QC metrics", model = "gpt-5.6-sol")
id3 <- pi_durable_request_id("analysis.Rmd", "qc-summary", "Summarize QC metrics", model = "gpt-6.1-sol")

identical(id1, id2)
#> [1] TRUE
identical(id1, id3)
#> [1] FALSE
c(same = id1, different_model = id3)
#>                                      same 
#> "piknit-2f0806e547b41e4583f52d3f031159de" 
#>                           different_model 
#> "piknit-90341fff3650099f65257aa9ca8c50db"
```

## Declaring R tools with replay semantics

Parked R tools are described with
[`pi_tool()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool.md).
Pure computations can be marked `replay = "safe"`; anything with
external side effects must be `"unsafe"`:

``` r

mean_tool <- pi_tool(
  fn = function(x) mean(x, na.rm = TRUE),
  name = "r_mean",
  description = "Compute the arithmetic mean of a numeric vector",
  params = list(type = "object", properties = list(x = list(type = "array"))),
  replay = "safe"
)

write_tool <- pi_tool(
  fn = function(path, text) writeLines(text, path),
  name = "r_write",
  description = "Write text to a file on disk",
  replay = "unsafe"
)

c(mean_tool = mean_tool$replay, write_tool = write_tool$replay)
#>  mean_tool write_tool 
#>     "safe"   "unsafe"
```

## Driving a durable agent from R

`pi_agent(backend = "durable")` defaults to `pi_durable_transport(url)`
(over `Rducknng`), and also accepts any
`transport = function(method, params)` — which makes durable workflows
testable in R without a network or external server.

Below is an executable in-process durable host demonstrating idempotent
`requestId` deduplication, `fork()`, `entries()`, `usage()`, and
`signal()`:

``` r

make_in_memory_host <- function() {
  state <- new.env(parent = emptyenv())
  state$next_sub <- 0L
  state$next_conv <- 1L
  state$model_calls <- 0L
  state$by_req <- list()
  state$entries <- list()
  state$signals <- list()

  function(method, params = list()) {
    if (method == "submit") {
      cid <- params$conversationId %||% 1L
      key <- paste(cid, params$requestId, sep = ":")
      if (!is.null(state$by_req[[key]])) {
        return(list(conversationId = cid, submissionId = state$by_req[[key]]))
      }
      state$next_sub <- state$next_sub + 1L
      state$model_calls <- state$model_calls + 1L
      sub_id <- state$next_sub
      state$by_req[[key]] <- sub_id
      state$entries[[length(state$entries) + 1L]] <- list(
        id = length(state$entries) + 1L,
        conversationId = cid,
        kind = "assistant",
        text = paste0("Answer #", state$model_calls, " for: ", params$prompt)
      )
      return(list(conversationId = cid, submissionId = sub_id))
    }
    if (method == "wait") {
      last <- state$entries[[length(state$entries)]]
      return(list(status = "done", reply = last$text, model = "faux"))
    }
    if (method == "fork") {
      state$next_conv <- state$next_conv + 1L
      return(list(conversationId = state$next_conv))
    }
    if (method == "entries") {
      return(list(items = state$entries))
    }
    if (method == "usage") {
      return(list(usage = list(turns = state$model_calls, input_tokens = state$model_calls * 12L)))
    }
    if (method == "signal") {
      state$signals[[length(state$signals) + 1L]] <- params
      return(list(result = "delivered"))
    }
    if (method == "close") return(NULL)
    stop("Unknown method: ", method)
  }
}

agent <- pi_agent(
  backend = "durable",
  transport = make_in_memory_host(),
  document = "durable-backend.Rmd",
  model = "faux"
)

# First call invokes the model; repeating the exact same chunk replays the stored result.
r1 <- agent$ask("Count variants per chromosome", label = "counts")
r2 <- agent$ask("Count variants per chromosome", label = "counts")
r1
#> Answer #1 for: Count variants per chromosome
identical(as.character(r1), as.character(r2))
#> [1] TRUE

# Transcript and usage arrive as plain data frames.
agent$entries()
#>   id conversationId      kind                                         text
#> 1  1              1 assistant Answer #1 for: Count variants per chromosome
agent$usage()
#>   turns input_tokens
#> 1     1           12

# Forking creates a new conversation handle without mutating the parent branch.
parent_id <- agent$conversation_id
agent$fork()
#> <environment: 0x5c03780e7da8>
#> attr(,"class")
#> [1] "pi_durable_agent"
c(parent = parent_id, fork = agent$conversation_id)
#> parent   fork 
#>      1      2

agent$close()
```

## DuckDB storage tables

The Node durable host in `inst/node/piknit-durable/` stores all records
in 8 DuckDB tables (`src/storage/sql/schema.sql`):

| Table | Purpose |
|----|----|
| `durable_meta` | Monotonic `next_id` and `next_seq` persisted across reopen |
| `durable_ids` | Global ID-to-record-type ownership index |
| `durable_conversations` | Conversation hierarchy (`parent_conversation_id`, `parent_at`, owner edges) |
| `durable_entries` | Append-only transcript entries with `commit_seq` and compaction `head` markers |
| `durable_tasks` | Latest task state (`status`, `abort_requested`, `background`) |
| `durable_submissions` | Admitted submissions indexed by `(conversation_id, request_id)` |
| `durable_documents` | Document incarnations (`created_at`, `retired_at`, scope and address keys) |
| `durable_document_revisions` | Base and delta revisions keyed by `(document_id, seq)` |
