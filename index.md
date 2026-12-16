# piknit

**Embed the [Pi](https://github.com/earendil-works) coding agent in R —
and turn document rendering into an executable integration test.**

Every block below is **evaluated live** when this README renders: live
Pi turns, live RPC streaming, multi-turn memory recall, fail-loud shell
checks, and a DuckDB-backed durable round-trip.

## Install

``` r

# remotes::install_github("sounkou-bioinfo/piknit")
library(piknit)
```

Needs the `pi` CLI on `PATH`. Configure defaults with
`options(piknit.model = ..., piknit.provider = ...)` or `PIKNIT_PI`.

## 1. Live `{pi}` engine

The chunk body is the prompt. At render time, `piknit` runs Pi, prints
the exact command invoked, fails the render on any non-zero exit, and
weaves the real reply in as a blockquote:

``` sh
'pi' --model 'openai-codex/gpt-5.6-sol' --no-session -p \
  'In one sentence, what is literate programming?'
```

> Literate programming combines code with human-readable explanation in
> a narrative that generates executable software.

## 2. Fail-loud `{pish}` engine

Any non-zero exit stops the render (never baking a failure into the
output). Valid JSON stdout is automatically fenced as `json`:

``` sh
pi auth check --provider openai-codex --json --no-refresh
```

``` json
{"status":"ready","provider":"openai-codex","authType":"oauth"}
```

## 3. R scripting API

### One-shot turn (`pi_run`)

``` r

pi_run("In one short sentence, what is a coding agent?")
#> A coding agent is an AI that autonomously inspects, writes, tests, and improves software.
```

### Streaming over `--mode rpc` (`pi_stream`)

``` r

deltas <- 0L
reply <- pi_stream(
  "Reply in five words: why test docs?",
  on_delta = function(chunk) deltas <<- deltas + 1L
)
deltas
#> [1] 6
reply
#> To ensure instructions stay correct.
```

### Multi-turn session memory (`pi_session`)

``` r

s <- pi_session()
s$ask("Remember the codeword QUARTZ-9. Reply with only: stored.")
#> Warning: No project session found with id 'piknit-1797450375-835759'; creating a new session with that id.
#> stored.
s$ask("What codeword did I ask you to remember? Reply with the codeword only.")
#> QUARTZ-9
```

## 4. Durable backend (`@earendil-works/pi-durable` + DuckDB)

For literate rendering, **durable execution** is the target
architecture:

- **Idempotent chunks**:
  [`pi_durable_request_id()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_request_id.md)
  hashes `(document, label, prompt, model)` so re-rendering after a
  crash returns the stored answer instead of paying twice.
- **Parked R tools**: `pi_tool(..., replay = c("safe", "unsafe"))`
  declares explicit replay semantics for R tools.
- **Plain DuckDB tables**: `inst/node/piknit-durable` implements
  `@earendil-works/pi-durable`’s 17-method `Storage` interface directly
  on DuckDB (`DucknngStorage`, passing 97/97
  `registerStorageConformance` tests including close/reopen after every
  commit), `DurableHost`, `openDurableEndpoint()` (NNG JSON-RPC over
  `ducknng`), and `createPiAuth()` delegating to `pi auth`.

### Live DuckDB durable round-trip (idempotency + reopen)

Runs `openDurableHost()` against a temporary file-backed DuckDB database
with `pi-ai`’s offline `faux` provider, submits the same `requestId`
twice, closes and reopens the database, and queries the DuckDB tables
directly:

``` r

script <- '
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fauxAssistantMessage, fauxProvider } from "@earendil-works/pi-ai/providers/faux";
import { openDurableHost } from "./src/index.ts";

const dir = await mkdtemp(join(tmpdir(), "piknit-readme-"));
const db = join(dir, "durable.duckdb");
try {
  const faux = fauxProvider({ provider: "faux", models: [{ id: "m1" }] });
  faux.setResponses([fauxAssistantMessage("Cached durable answer from DuckDB.")]);

  const h1 = await openDurableHost({ path: db, provider: faux.provider, model: "m1" });
  const reqId = "piknit-readme-chunk-1";
  const first = await h1.submit({ prompt: "Summarize results", requestId: reqId });
  const waited = await h1.wait({ submissionId: first.submissionId });
  const replay = await h1.submit({ prompt: "Summarize results", requestId: reqId });
  await h1.close();

  const h2 = await openDurableHost({ path: db, provider: faux.provider, model: "m1" });
  const afterReopen = await h2.submit({ prompt: "Summarize results", requestId: reqId });
  const reader = await h2.storage.duckdbConnection.runAndReadAll(`
    SELECT
      (SELECT COUNT(*) FROM durable_conversations) AS conversations,
      (SELECT COUNT(*) FROM durable_entries) AS entries,
      (SELECT COUNT(*) FROM durable_submissions) AS submissions
  `);
  const [counts] = reader.getRowObjects();
  console.log(JSON.stringify({
    reply: waited.reply,
    same_submission_on_replay: first.submissionId === replay.submissionId,
    same_submission_after_reopen: first.submissionId === afterReopen.submissionId,
    conversations: Number(counts.conversations),
    entries: Number(counts.entries),
    submissions: Number(counts.submissions)
  }));
  await h2.close();
} finally {
  await rm(dir, { recursive: true, force: true });
}
'
out <- local({
  old <- setwd("inst/node/piknit-durable")
  on.exit(setwd(old), add = TRUE)
  system2("node", c("--input-type=module"), input = script, stdout = TRUE)
})
if (!is.null(attr(out, "status")) && attr(out, "status") != 0L) stop("Durable node check failed")
as.data.frame(jsonlite::fromJSON(paste(out, collapse = "\n")))
#>                                reply same_submission_on_replay
#> 1 Cached durable answer from DuckDB.                      TRUE
#>   same_submission_after_reopen conversations entries submissions
#> 1                         TRUE             1       2           1
```

### Live R durable client

``` r

req_id <- pi_durable_request_id("README.Rmd", "summary", "Summarize the run", model = "openai-codex/gpt-5.6-sol")
tool <- pi_tool(
  fn = function(x) mean(x),
  name = "r_mean",
  description = "Compute the arithmetic mean of a numeric vector",
  replay = "safe"
)
c(request_id = req_id, tool_name = tool$name, replay = tool$replay)
#>                                request_id 
#> "piknit-181811c1139558fdb29235bc0dc7155a" 
#>                                 tool_name 
#>                                  "r_mean" 
#>                                    replay 
#>                                    "safe"
```

## Vignettes

- [`vignette("literate-engines", package = "piknit")`](https://sounkou-bioinfo.github.io/piknit/articles/literate-engines.md)
  — `{pi}`, `{pish}`,
  [`pi_run()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_run.md),
  [`pi_stream()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_stream.md),
  and
  [`pi_session()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_session.md).
- [`vignette("durable-backend", package = "piknit")`](https://sounkou-bioinfo.github.io/piknit/articles/durable-backend.md)
  — `DucknngStorage`, `pi_agent(backend = "durable")`, idempotent
  `requestId`s, and parked R tools.

## License

GPL (\>= 2) © sounkou-bioinfo
