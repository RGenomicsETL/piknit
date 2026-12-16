# Open a Pi agent client

Unified entry point for both backends (`backend = "durable"` or
`"cli"`). Both expose `ask(prompt, schema = NULL, on_delta = NULL, ...)`
and `slash(command, args = NULL, ...)` with streaming (`on_delta`),
structured output (`schema`), and file attachments (`files`) as
parameters.

## Usage

``` r
pi_agent(backend = c("durable", "cli", "rpc"), ...)
```

## Arguments

- backend:

  Either `"durable"` (default) or `"cli"` (`"rpc"` is accepted as an
  alias for `"cli"`).

- ...:

  For `backend = "durable"`: `url`, `transport`, `conversation_id`,
  `document`, `label`, `model`, `tools`, and defaults passed to
  `submit`. For `backend = "cli"`: defaults passed to
  [`pi_run()`](https://rgenomicsetl.github.io/piknit/reference/pi_run.md)
  /
  [`pi_stream()`](https://rgenomicsetl.github.io/piknit/reference/pi_stream.md).

## Value

For `backend = "durable"`, a `pi_durable_agent` environment with:

- `submit(prompt, schema = NULL, request_id = NULL, ...)`: non-blocking;
  returns a `pi_submission` handle.

- `wait(handle = NULL, on_delta = NULL, timeout_ms = NULL)`: settles a
  submission, streaming live `LiveDoc` text deltas to `on_delta` and
  automatically executing any registered R `tools`.

- `ask(prompt, schema = NULL, on_delta = NULL, request_id = NULL, ...)`:
  `wait(submit(...), on_delta = on_delta)`.

- `stream(prompt, on_delta = NULL, ...)`: alias for
  `ask(prompt, on_delta = on_delta, ...)`.

- `classify(state, schema, model = NULL, details = FALSE)`: stateless
  calibrated decision/classifier call reusing
  [`pi_type_object()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)
  ([`pi_type_enum()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md),
  [`pi_type_boolean()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md),
  [`pi_type_number()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)).

- `configure(model = NULL, thinking = NULL, instructions = NULL, max_turns = NULL, compaction = NULL)`:
  update agent settings (including mid-turn model/thinking switches and
  auto-compaction settings).

- `compact(instructions = NULL)`: trigger manual context compaction.

- `reset(handoff = NULL)`: start a fresh context with optional handoff
  text.

- `rename(name)`, `sessions(limit = 100L, cursor = NULL)`, and
  `resume(session = NULL)`: name, list, and resume persisted durable
  conversations by name, numeric ID, or most recent (`NULL`). Also works
  via `agent$slash("resume", ...)`.

- `fork(at_entry_id = NULL)`, `entries(limit = 100L, cursor = NULL)`,
  `usage()`, `abort(...)`, `signal(...)`, `steer(...)`, and
  [`close()`](https://rdrr.io/r/base/connections.html).

For `backend = "cli"`, a `pi_cli_agent` (also `pi_rpc_agent`) list with
`ask(prompt, schema = NULL, on_delta = NULL, ...)`, `stream(...)`, and
[`close()`](https://rdrr.io/r/base/connections.html).

## Examples

``` r
if (FALSE) { # \dontrun{
host <- pi_durable_start(model = "openai-codex/gpt-5.6-sol")
agent <- host$agent(document = "report.Rmd")
agent$ask("Summarize the results", on_delta = cat)
agent$close()
host$stop()
} # }
```
