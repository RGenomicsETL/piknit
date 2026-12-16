# piknit

**Embed the [Pi](https://github.com/earendil-works) coding agent in R —
durable in DuckDB, scriptable from R, and executable inside knitr
documents.**

Every output below is **evaluated live** against
`openai-codex/gpt-5.6-sol` when this README renders.

| Surface | What it does |
|----|----|
| [`pi_agent()`](https://rgenomicsetl.github.io/piknit/reference/pi_agent.md), [`pi_chat()`](https://rgenomicsetl.github.io/piknit/reference/pi_chat.md) | One agent object (`durable` or `cli`) for sync, live streaming (`on_delta`), structured output (`schema`), async (`submit`/`wait`), `classify()`, `fork()`, `compact()`, `resume()`, and an interactive console REPL |
| [`pi_map()`](https://rgenomicsetl.github.io/piknit/reference/pi_map.md) | Concurrent, DuckDB-resumable batch extraction returning typed R lists or data frames |
| [`pi_tool()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool.md), [`pi_tool_from_fn()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool_from_fn.md), [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md), [`pi_extension_workspace()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_workspace.md) | Turn any R function into a live tool, author Pi extensions (durable + `pi -e`), or attach a persistent R workspace + graphics device ([`pi_image()`](https://rgenomicsetl.github.io/piknit/reference/pi_image.md)) for closed-loop vision |
| [`pi_commands()`](https://rgenomicsetl.github.io/piknit/reference/pi_slash.md), [`pi_skills()`](https://rgenomicsetl.github.io/piknit/reference/pi_slash.md), [`pi_slash()`](https://rgenomicsetl.github.io/piknit/reference/pi_slash.md) | List and invoke installed Pi slash commands, skills, and inspect active RPC state ([`pi_state()`](https://rgenomicsetl.github.io/piknit/reference/pi_slash.md)) |
| `{pi}` & `{pish}` | Literate knitr engines for R Markdown and Quarto |

## Install & setup

Install `piknit` and `Rducknng` from [RGenomicsETL
R-universe](https://rgenomicsetl.r-universe.dev):

``` r

install.packages(
  c("piknit", "Rducknng"),
  repos = c("https://rgenomicsetl.r-universe.dev", "https://cloud.r-project.org")
)
```

Requires the `pi` CLI on `PATH`
(`npm install -g @earendil-works/pi-coding-agent` and
`pi auth login <provider>`). For the durable DuckDB + NNG backend,
install its Node runtime dependencies once and verify with
[`pi_durable_doctor()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_doctor.md):

``` r

pi_durable_setup()
```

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

## 1. One agent interface (`pi_agent`)

Start a local durable host with
[`pi_durable_start()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_start.md)
(listens on a local `ipc://` socket beside the DuckDB file by default,
or any `tcp://`, `tls+tcp://`, `ws://`, or `wss://` URL via `listen =`),
then open an agent. For CLI turns without a DuckDB host, use
`pi_agent(backend = "cli")`.

``` r

host <- pi_durable_start(model = "openai-codex/gpt-5.6-sol")
agent <- host$agent(document = "README.Rmd")
```

### Multi-turn memory & live streaming

Pass `on_delta` to stream text deltas as they arrive:

``` r

agent$ask("Remember the codeword QUARTZ-9. Reply with only: stored.")
#> stored
agent$ask("What codeword did I ask you to remember? Reply with the codeword only.")
#> QUARTZ-9

chunks <- 0L
reply <- agent$ask(
  "In one short sentence, explain what a durable agent turn is.",
  on_delta = function(delta) chunks <<- chunks + 1L
)
list(reply = as.character(reply), live_chunks = chunks)
#> $reply
#> [1] "A durable agent turn persists its state and results so work can resume reliably after interruptions."
#> 
#> $live_chunks
#> [1] 3
```

### Structured output (`schema =`)

Pass a `pi_type_*()` schema to `ask()` to get a validated R list
directly:

``` r

schema <- pi_type_object(
  language = pi_type_string("Primary language"),
  paradigm = pi_type_enum(c("literate", "imperative", "functional"))
)

agent$ask("Classify R Markdown / knitr.", schema = schema)
#> $language
#> [1] "R"
#> 
#> $paradigm
#> [1] "literate"
```

## 2. Non-blocking async (`submit` / `wait`) & resumable batches (`pi_map`)

`submit()` returns a `pi_submission` handle immediately. `wait()`
collects the reply and streams live deltas when `on_delta` is supplied.
Each turn can carry a deterministic `request_id`
([`pi_durable_request_id()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_request_id.md)),
so repeated runs replay completed turns from DuckDB.

``` r

h1 <- agent$submit("Reply with only the number 1.", label = "async-1")
h2 <- agent$submit("Reply with only the number 2.", label = "async-2")

async_chunks <- 0L
c(
  second = as.character(agent$wait(h2, on_delta = function(d) async_chunks <<- async_chunks + 1L)),
  first  = as.character(agent$wait(h1))
)
#> second  first 
#>    "2"    "1"
async_chunks
#> [1] 1
```

[`pi_map()`](https://rgenomicsetl.github.io/piknit/reference/pi_map.md)
fans out a vector of prompts concurrently (`concurrent = TRUE`) with
per-item durable `request_id`s and returns a typed data frame when
`schema` is given:

``` r

item_schema <- pi_type_object(
  pkg = pi_type_string("Package name"),
  role = pi_type_enum(c("data", "viz", "stats", "other"))
)

pi_map(
  agent,
  c("Classify the R package dplyr.", "Classify the R package ggplot2."),
  schema = item_schema,
  label = "pkg-classify"
)
#>       pkg role
#> 1   dplyr data
#> 2 ggplot2  viz
```

``` r

agent$close()
pi_durable_stop(host)
```

## 3. Persistent R workspace, statistics & closed-loop vision (`pi_extension_workspace`)

[`pi_extension_workspace()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_workspace.md)
gives Pi a persistent R environment (`r_ls`, `r_eval`) for context
offloading and a headless graphics device (`r_plot`) that returns base64
PNG blocks
([`pi_image()`](https://rgenomicsetl.github.io/piknit/reference/pi_image.md))
straight to vision-capable models:

``` r

ws <- new.env(parent = globalenv())
set.seed(42)
n <- 40
x <- seq(1, 20, length.out = n)
y <- 2.5 * x + 10 + rnorm(n, sd = 2)
y[25] <- 140
ws$assay <- data.frame(dose = x, response = y, sample_id = sprintf("S%02d", seq_len(n)))

rext <- pi_extension_workspace(envir = ws, plot_dir = "man/figures")
vis_host <- pi_durable_start(model = "openai-codex/gpt-5.6-sol", extensions = rext)
vis_agent <- vis_host$agent(document = "README.Rmd")

vis_agent$ask(paste(
  "Inspect the workspace with r_ls, fit lm(response ~ dose, data = assay) with r_eval,",
  "and draw a scatter plot with the OLS fit line using r_plot(filename = 'readme-vision.png').",
  "Look at the rendered plot image and report in two sentences: (1) R-squared and slope,",
  "(2) the visual anomaly and which sample_id causes it."
))
#> The model has R² = 0.4558 and a slope of 2.5297.  
#> The plot shows one extreme high-response outlier, caused by sample_id S25.

vis_agent$ask(paste(
  "Refit the OLS model excluding that outlier in r_eval and report the new R-squared and slope in one sentence."
))
#> Excluding S25, the model has R² = 0.9733 and a slope of 2.3585.

vis_agent$close()
pi_durable_stop(vis_host)
```

![Dose-response plot rendered by R and visually inspected by
Pi](reference/figures/readme-vision.png)

Dose-response plot rendered by R and visually inspected by Pi

Wrap any R function into a live Pi tool automatically with
[`pi_tool_from_fn()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool_from_fn.md)
(deriving the JSON Schema from
[`formals()`](https://rdrr.io/r/base/formals.html), default types, and
package Rd docs), or launch an interactive console REPL with
`pi_chat(extensions = pi_extension_workspace())`:

``` r

r_secret_formula <- function(x, scale = 42, offset = 7) {
  as.numeric(x) * as.numeric(scale) + as.numeric(offset)
}

tool_host <- pi_durable_start(
  model = "openai-codex/gpt-5.6-sol",
  tools = pi_tool_from_fn(r_secret_formula, description = "Compute x * scale + offset in R")
)
tool_agent <- tool_host$agent(document = "README.Rmd")
tool_agent$ask("Call r_secret_formula with x = 3 and reply with only the returned number.")
#> 133
tool_agent$close()
pi_durable_stop(tool_host)
```

## 4. Literate knitr engines (`{pi}` & `{pish}`)

`{pi}` uses the chunk body as the prompt, prints the command invoked,
fails the render on any non-zero exit, and weaves the reply in as a
blockquote:

``` sh
'pi' --model 'openai-codex/gpt-5.6-sol' --no-session -p \
  'In one sentence, what is literate programming?'
```

> Literate programming combines code with human-readable explanation in
> a document organized for understanding.

`{pish}` runs fail-loud shell checks during document rendering and
automatically fences valid JSON stdout:

``` sh
pi auth check --provider openai-codex --json --no-refresh
```

``` json
{"status":"ready","provider":"openai-codex","authType":"oauth"}
```

## Vignettes

- [`vignette("r-extensions-and-vision", package = "piknit")`](https://rgenomicsetl.github.io/piknit/articles/r-extensions-and-vision.md)
  —
  [`pi_extension_workspace()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_workspace.md),
  [`pi_image()`](https://rgenomicsetl.github.io/piknit/reference/pi_image.md),
  context offloading, closed-loop vision diagnostics, and authoring
  `pi -e` extensions in R.
- [`vignette("literate-engines", package = "piknit")`](https://rgenomicsetl.github.io/piknit/articles/literate-engines.md)
  — `{pi}`, `{pish}`, `pi_agent(backend = "cli")`, `files =`, and CLI
  maintenance helpers
  ([`pi_models()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md),
  [`pi_install()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md),
  [`pi_update()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md)).
- [`vignette("durable-execution", package = "piknit")`](https://rgenomicsetl.github.io/piknit/articles/durable-execution.md)
  —
  [`pi_durable_start()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_start.md),
  DuckDB persistence, idempotent `requestId`s, `fork()`, `entries()`,
  `usage()`, and crash/reopen recovery.
- [`vignette("structured-and-batch", package = "piknit")`](https://rgenomicsetl.github.io/piknit/articles/structured-and-batch.md)
  — `pi_type_*()` schemas, structured `ask()`, and resumable
  [`pi_map()`](https://rgenomicsetl.github.io/piknit/reference/pi_map.md)
  batches.

## License

GPL (\>= 2) © Sounkou Toure
