# Changelog

## piknit (development version)

- **DuckDB durable backend (`inst/node/piknit-durable/`)**:
  - `DucknngStorage` implementing `@earendil-works/pi-durable@1.10.0`’s
    17-method `Storage` interface over plain DuckDB tables (97/97
    `registerStorageConformance` tests across `:memory:`, file-backed,
    and close+reopen after every commit).
  - `DurableHost`, `openDurableEndpoint()` (NNG JSON-RPC over
    `ducknng`), `createPiAuth()` (`pi auth` CLI delegation),
    `createParkedRTool()` + `ParkedJobQueue`, and `observeLiveText()` /
    `streamDurableTurn()`.
- **R durable client & host lifecycle**:
  - [`pi_durable_doctor()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_doctor.md),
    [`pi_durable_setup()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_setup.md),
    [`pi_durable_start()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_start.md),
    and
    [`pi_durable_stop()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_stop.md)
    (with `--faux` offline mode, `--pi-bin` propagation, and safe
    `.piknit-durable-managed` ownership checks).
  - `pi_agent(backend = "durable")` with non-blocking
    `submit()`/`wait()`, automatic R-tool proxy loop
    (`pi_durable_start(tools = ...)`), `fork()`, `entries()`, and
    `usage()` data frames.
  - `{pi}` knitr engine now supports `backend = "durable"` with
    deterministic
    [`pi_durable_request_id()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_request_id.md);
    `{pish}` now honours `eval = FALSE`.
- **Structured output, resumable batches, & CLI updates**:
  - `pi_type_*()` JSON Schema builders,
    [`pi_parse_structured()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_parse_structured.md),
    [`pi_ask_structured()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_ask_structured.md),
    and concurrent resumable
    [`pi_map()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_map.md).
  - Updated
    [`pi_run()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_run.md)
    and
    [`pi_stream()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_stream.md)
    with `files =` (`@<path>` passthrough), current Pi CLI
    isolation/tool/prompt flags, `extra_args`, and `agent_settled`.
  - Added thin Pi CLI maintenance helpers:
    [`pi_cli()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
    [`pi_install()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
    [`pi_remove()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
    [`pi_update()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
    [`pi_list()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
    [`pi_models()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
    [`pi_auth_check()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md).
  - Added hex sticker (`man/figures/logo.png`) and 3 pre-compiled live
    vignettes (`literate-engines`, `durable-execution`,
    `structured-and-batch`).

## piknit 0.1.2

- `pi` cells fail the render when Pi exits nonzero and support
  `no_extensions=TRUE` for isolated explicit extension loading.

## piknit 0.1.1

- Rendered `pi` commands now pass wrapped prompts as exactly one shell
  argument and show the provider, thinking, extension, and session
  options used live.

## piknit 0.1.0

First release.

### Engines

- `pi` knitr engine — the chunk body is a prompt; a live Pi agent turn
  runs at render time and its real reply is woven in as a blockquote,
  under the exact command used. Chunk options `model`, `provider`,
  `extension`, `session`, `thinking`, and `timeout` are honoured; the
  default model is the small, fast `gpt-5.3-codex-spark` so a live turn
  is seconds, not minutes.
- `pish` knitr engine — run a shell command *fail-loud*: a non-zero exit
  stops the render (never bakes a failure as an answer), and JSON output
  is fenced as `json` for syntax highlighting.

### API

- [`pi_run()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_run.md)
  — one non-interactive agent turn, returned as a `pi_reply`. A `dir`
  argument sets the project root the agent starts in (pi treats the
  working directory as the project root, scoping its file tools and
  relative paths).
- [`pi_stream()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_stream.md)
  — stream a turn over `pi --mode rpc`: assistant text arrives as deltas
  (an `on_delta` callback) and every parsed event through `on_event`;
  the turn ends on pi’s `agent_end`. Uses processx + jsonlite
  (suggested).
- `pi_reply` — an S3 class (character lines + `prompt`/`model`
  attributes) with a [`print()`](https://rdrr.io/r/base/print.html)
  method that writes the reply plainly, so it renders as the agent wrote
  it in a console, script, or knitr chunk — not as a quoted vector.
- [`pi_session()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_session.md)
  — a persistent session whose `ask()` turns share conversation memory
  via a stable `--session-id`, without holding a long-lived process.
- [`wrap_prompt()`](https://sounkou-bioinfo.github.io/piknit/reference/wrap_prompt.md)
  — wrap a long prompt onto short, still-runnable shell lines.
- [`register_engines()`](https://sounkou-bioinfo.github.io/piknit/reference/register_engines.md)
  — (re)register the engines with knitr.

### Notes

- Licensed GPL (\>= 2); no license text is vendored — the `License`
  field references the standard.

### Roadmap

- A persistent single-process session over `pi --mode rpc` (reusing one
  process across `ask()` turns, building on
  [`pi_stream()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_stream.md)’s
  protocol handling). Today
  [`pi_session()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_session.md)
  gets continuity from `--session-id` — robust (no wedged long-lived
  process) at the cost of a spawn per turn.
