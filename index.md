# piknit

**Embed the [Pi](https://github.com/earendil-works) coding agent in R —
and turn document rendering into an executable integration test.**

Every block below is **evaluated live** when this README renders: live
Pi turns, live RPC streaming, multi-turn memory recall, fail-loud shell
checks, and a DuckDB-backed durable round-trip.

## Install

### Basic (CLI & knitr engines)

``` r

# remotes::install_github("sounkou-bioinfo/piknit")
library(piknit)
```

Needs the `pi` CLI on `PATH`
(`npm install -g @earendil-works/pi-coding-agent` and
`pi auth login <provider>`). Configure defaults with
`options(piknit.model = "provider/id")` or `PIKNIT_PI`.

### Durable backend (DuckDB + NNG + live R tools + resumable batches)

``` r

install.packages(c("processx", "DBI", "jsonlite"))
# Install Rducknng from RGenomicsETL (https://github.com/RGenomicsETL/ducknng)
# remotes::install_github("RGenomicsETL/ducknng", subdir = "r/Rducknng")

library(piknit)
pi_durable_setup()   # installs Node dependencies into a writable user cache dir
pi_durable_doctor()  # verifies node >= 22.19, pi auth, Rducknng, ducknng, and deps
```

Quick offline smoke test (zero API calls):

``` r

host <- pi_durable_start(extra_args = "--faux")
host$agent()$ask("hello durable")
pi_durable_stop(host)
```

## 1. Live `{pi}` engine

The chunk body is the prompt. At render time, `piknit` runs Pi, prints
the exact command invoked, fails the render on any non-zero exit, and
weaves the real reply in as a blockquote:

``` sh
'pi' --model 'openai-codex/gpt-5.6-sol' --no-session -p \
  'In one sentence, what is literate programming?'
```

> Literate programming is writing software as a human-readable
> explanation interwoven with executable code.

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
#> A coding agent is an AI that autonomously inspects, writes, tests, and fixes code.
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
#> Tests keep documented behavior accurate.
```

### Multi-turn session memory (`pi_session`)

``` r

s <- pi_session()
s$ask("Remember the codeword QUARTZ-9. Reply with only: stored.")
#> Warning: No project session found with id 'piknit-1797455818-701234'; creating a new session with that id.
#> stored.
s$ask("What codeword did I ask you to remember? Reply with the codeword only.")
#> QUARTZ-9
```

## 4. Durable backend (`@earendil-works/pi-durable` + DuckDB)

For literate rendering and batch extraction, **durable execution** gives
you:

- **Idempotent turns**:
  [`pi_durable_request_id()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_request_id.md)
  hashes `(document, label, prompt, model)` so re-rendering or resuming
  an interrupted
  [`pi_map()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_map.md)
  replays completed items from DuckDB instead of paying twice.
- **Structured output & batching**: `pi_type_*` JSON Schema builders,
  [`pi_ask_structured()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_ask_structured.md),
  and resumable
  [`pi_map()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_map.md)
  returning typed R lists and data frames.
- **Parked R tools**: `pi_tool(..., replay = c("safe", "unsafe"))` with
  [`pi_tool_registry()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool_registry.md),
  [`pi_tool_dispatch()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool_dispatch.md),
  and
  [`pi_tool_reply()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool_reply.md).
- **Host lifecycle from R**:
  [`pi_durable_doctor()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_doctor.md),
  [`pi_durable_setup()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_setup.md),
  [`pi_durable_start()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_start.md),
  and
  [`pi_durable_stop()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_stop.md).

``` r

pi_durable_doctor()
#> <pi_durable_doctor> /usr/local/lib/R/site-library/piknit/node/piknit-durable 
#> [ OK ] node      24.14.1 at /root/.nvm/versions/node/v24.14.1/bin/node
#> [ OK ] pi        /root/bin/pi
#> [ OK ] pi auth   openai-codex/gpt-5.6-sol ready
#> [ OK ] Rducknng  0.1.2.9000.0.1.2
#> [ OK ] R deps    processx, DBI, jsonlite
#> [ OK ] ducknng   /root/pi-ducknng/vendor/ducknng/build/release/ducknng.duckdb_extension
#> [ OK ] npm       /root/.nvm/versions/node/v24.14.1/bin/npm
#> [ OK ] node deps /usr/local/lib/R/site-library/piknit/node/piknit-durable
```

``` r

schema <- pi_type_object(
  language = pi_type_string("Programming language"),
  paradigm = pi_type_enum(c("literate", "imperative", "functional"))
)

pi_durable_request_id("README.Rmd", "summary", "Classify piknit", model = "openai-codex/gpt-5.6-sol")
#> [1] "piknit-7533dd814041cfda765e22df1067c639"
pi_parse_structured('{"language":"R","paradigm":"literate"}', schema)
#> $language
#> [1] "R"
#> 
#> $paradigm
#> [1] "literate"
```

### Non-blocking `submit()`/`wait()` and concurrent `pi_map()`

`agent$submit()` returns a `pi_submission` handle immediately without
blocking R; `agent$wait()` settles it (and automatically pumps any
registered R tools).
[`pi_map()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_map.md)
submits all prompts upfront (`concurrent = TRUE`) with deterministic
per-item `requestId`s so interrupted batches resume from DuckDB without
re-paying completed rows.

[`pi_durable_start()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_start.md)
defaults to a local `ipc://` socket beside the DuckDB file and forwards
any `ducknng` NNG URL passed to `listen =` / `url =`.

``` r

host <- pi_durable_start(extra_args = "--faux")
agent <- host$agent(document = "README.Rmd")

# Non-blocking submit -> collect in any order
h1 <- agent$submit("first task", label = "t1")
h2 <- agent$submit("second task", label = "t2")
c(as.character(agent$wait(h2)), as.character(agent$wait(h1)))
#> [1] "faux: second task" "faux: first task"

# Concurrent durable fan-out
unlist(lapply(pi_map(agent, c("alpha", "beta", "gamma")), as.character))
#> [1] "faux: alpha" "faux: beta"  "faux: gamma"

agent$close()
pi_durable_stop(host)
```

### R functions as live agent tools (`pi_tool`)

Pass
[`pi_tool()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool.md)
objects directly to `pi_durable_start(tools = ...)`. Like
`pi-claude-code` in reverse, Pi exposes them as proxy tools and bounces
every model tool call straight back to your live R session:

``` r

r_secret_formula <- pi_tool(
  fn = function(x) as.numeric(x) * 42 + 7,
  name = "r_secret_formula",
  description = "Apply the secret R formula to a number x",
  params = pi_type_object(x = pi_type_number("Input number"))
)

host <- pi_durable_start(model = "openai-codex/gpt-5.6-sol", tools = r_secret_formula)
agent <- host$agent(document = "README.Rmd")
agent$ask("Call r_secret_formula with x = 3 and reply with only the returned number.")
#> 133
agent$close()
pi_durable_stop(host)
```

## Vignettes

- [`vignette("literate-engines", package = "piknit")`](https://sounkou-bioinfo.github.io/piknit/articles/literate-engines.md)
  — `{pi}`, `{pish}`,
  [`pi_run()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_run.md),
  `files =`,
  [`pi_stream()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_stream.md),
  [`pi_session()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_session.md),
  and CLI maintenance helpers.
- [`vignette("durable-execution", package = "piknit")`](https://sounkou-bioinfo.github.io/piknit/articles/durable-execution.md)
  —
  [`pi_durable_start()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_start.md),
  DuckDB persistence, idempotent `requestId`s, `fork()`, and
  crash/reopen recovery.
- [`vignette("structured-and-batch", package = "piknit")`](https://sounkou-bioinfo.github.io/piknit/articles/structured-and-batch.md)
  — `pi_type_*()` schemas,
  [`pi_ask_structured()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_ask_structured.md),
  and resumable
  [`pi_map()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_map.md)
  batches.

## License

GPL (\>= 2) © sounkou-bioinfo
