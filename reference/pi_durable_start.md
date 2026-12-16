# Start a durable host

Spawns the durable Pi host (`node src/cli.ts`) as a background process
and waits until it serves on a ducknng endpoint. Model credentials are
resolved through `pi auth`. The host keeps its conversations in `db`, so
a restarted host resumes them.

## Usage

``` r
pi_durable_start(
  db = tempfile("piknit-", fileext = ".duckdb"),
  model = getOption("piknit.model"),
  listen = NULL,
  extension_path = NULL,
  dir = NULL,
  timeout = 15,
  tools = NULL,
  extensions = NULL,
  extra_args = character()
)
```

## Arguments

- db:

  DuckDB file holding the durable state.

- model:

  Default model as `"provider/id"`, or `NULL`.

- listen:

  ducknng URL to listen on. `NULL` uses an IPC socket next to `db`.

- extension_path:

  ducknng extension binary. `NULL` uses `PIKNIT_DUCKNNG_EXTENSION` or a
  known local build.

- dir:

  Host directory; see
  [`pi_durable_doctor()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_doctor.md).

- timeout:

  Seconds to wait for the host to listen.

- tools:

  Optional `pi_tool` or list of `pi_tool` objects from
  [`pi_tool()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool.md).
  Registered as proxy tools on the host so model tool calls bounce back
  and execute directly in your live R session.

- extensions:

  Optional
  [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
  or list of
  [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
  objects whose tools, system-prompt sections, and slash commands are
  registered on the host.

- extra_args:

  Further command-line arguments for the host, e.g. `"--faux"` for an
  offline echo model.

## Value

A `pi_durable_host` environment with fields `url`, `db`, `process` (a
[`processx::process`](http://processx.r-lib.org/reference/process.md))
and `log` (the host's stderr file), and methods `agent(...)`, which
calls
[`pi_agent()`](https://rgenomicsetl.github.io/piknit/reference/pi_agent.md)
on this host, and [`stop()`](https://rdrr.io/r/base/stop.html).

## Examples

``` r
if (FALSE) { # \dontrun{
host <- pi_durable_start(model = "anthropic/claude-sonnet-5-5")
agent <- host$agent(document = "report.Rmd")
agent$ask("Summarize the results")
host$stop()
} # }
```
