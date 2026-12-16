# Open a Pi agent client

The durable backend submits idempotent turns to a persistent host.
Supply a transport function to use a custom client without Rducknng.
Request fields use the host's camel-case names (`conversationId`,
`taskId`, `requestId`).

## Usage

``` r
pi_agent(backend = c("durable", "rpc"), ...)
```

## Arguments

- backend:

  Either "durable" or "rpc". The RPC backend uses
  [`pi_stream()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_stream.md).

- ...:

  For the durable backend: `url`, `transport`, `conversation_id`,
  `document`, `label`, `model`, and defaults passed to `submit`. For
  RPC: defaults passed to
  [`pi_stream()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_stream.md).
  Per-turn arguments override defaults.

## Value

For the durable backend, a `pi_durable_agent` environment with
`submit(prompt, request_id = NULL, ...)` (non-blocking, returns a
`pi_submission` handle), `wait(handle = NULL, timeout_ms = NULL)`
(settles a submission and pumps any registered R `tools`),
`ask(prompt, request_id = NULL, ...)` (`wait(submit(...))`),
`stream(prompt, on_delta = NULL, ...)`, `steer(prompt, ...)`,
`abort(...)`, `fork(at_entry_id = NULL)`,
`entries(limit = 100L, cursor = NULL)`, `usage()`,
`signal(name, payload = list(), task_id = NULL, key = NULL)`, and
[`close()`](https://rdrr.io/r/base/connections.html) methods. `ask()`,
`wait()`, and `stream()` return a
[pi_reply](https://sounkou-bioinfo.github.io/piknit/reference/pi_reply.md).
`fork()` updates `conversation_id` and returns the same client.
`entries()` and `usage()` return data frames; the entries frame carries
its pagination `cursor` as an attribute. `stream()` delivers persisted
assistant text through `on_delta`; live incremental streaming is
available in the Node host (`streamDurableTurn()`). Closing a client
releases its transport, not the durable conversation.

## Examples

``` r
if (FALSE) { # \dontrun{
agent <- pi_agent(url = "ipc:///tmp/piknit.ipc", document = "report.Rmd")
agent$ask("Summarize the results", label = "summary")
agent$close()
} # }
```
