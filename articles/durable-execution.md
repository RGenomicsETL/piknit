# Durable Agents on DuckDB

## Why durable execution

Ephemeral agent turns start from zero on every render. If step 8 of a
10-step report fails, steps 1–7 pay for new model calls on the next run.

`piknit`’s durable backend runs `@earendil-works/pi-durable` on top of
`DucknngStorage` (plain DuckDB tables) served over `ducknng` NNG
JSON-RPC:

- **Idempotent turns**: every submission carries a deterministic
  `requestId`; re-submitting after a crash or re-knit returns the stored
  answer without calling the model again.
- **Branching**: `fork()` creates a child conversation sharing the
  parent prefix.
- **SQL-native state**: conversations, entries, submissions, tasks, and
  usage live in standard DuckDB tables you can query directly from R.

## Environment check

``` r

pi_durable_doctor()
#> <pi_durable_doctor> /usr/local/lib/R/site-library/piknit/node/piknit-durable 
#> [ OK ] node      24.14.1 at /root/.nvm/versions/node/v24.14.1/bin/node
#> [ OK ] pi        /root/bin/pi
#> [ OK ] pi auth   openai-codex/gpt-5.6-sol ready
#> [ OK ] Rducknng  0.1.2.9000.0.1.2
#> [ OK ] ducknng   /root/pi-ducknng/vendor/ducknng/build/release/ducknng.duckdb_extension
#> [ OK ] node deps /usr/local/lib/R/site-library/piknit/node/piknit-durable
```

## Starting a durable host and proving idempotency

[`pi_durable_start()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_start.md)
launches the local Node durable endpoint backed by a DuckDB file and
connects R through `Rducknng`:

``` r

db <- tempfile("piknit-vignette-", fileext = ".duckdb")
host <- pi_durable_start(db = db, model = "openai-codex/gpt-5.6-sol")
agent <- host$agent(document = "durable-execution.Rmd")

# First call invokes the model; repeating the exact same chunk replays from DuckDB.
r1 <- agent$ask("In one short sentence, what is idempotency?", label = "idempotency")
r2 <- agent$ask("In one short sentence, what is idempotency?", label = "idempotency")
r1
#> Idempotency means repeating an operation produces the same result as doing it once.
identical(as.character(r1), as.character(r2))
#> [1] TRUE
```

## Inspecting transcripts, usage, and branching

Transcript entries and token usage come back as plain R data frames:

``` r

entries <- agent$entries()
entries[, intersect(c("id", "conversationId", "kind"), names(entries)), drop = FALSE]
#>   id conversationId         kind
#> 1  7              1      pi.user
#> 2 10              1 pi.assistant

agent$usage()
#>         models tools
#> 1 list(inp....

parent_id <- agent$conversation_id
agent$fork()
#> <environment: 0x5b50d7c22cd0>
#> attr(,"class")
#> [1] "pi_durable_agent"
c(parent = parent_id, fork = agent$conversation_id)
#> parent   fork 
#>      1     11
```

## Crash/reopen persistence in DuckDB

Closing the host and reopening it on the same `.duckdb` file preserves
every conversation, entry, and idempotency key:

``` r

agent$close()
pi_durable_stop(host)

host2 <- pi_durable_start(db = db, model = "openai-codex/gpt-5.6-sol")
agent2 <- host2$agent(document = "durable-execution.Rmd")
r3 <- agent2$ask("In one short sentence, what is idempotency?", label = "idempotency")
identical(as.character(r1), as.character(r3))
#> [1] TRUE

agent2$close()
pi_durable_stop(host2)
unlink(c(db, paste0(db, ".wal")))
```
