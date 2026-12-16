# Author a Pi extension in R

Bundles R-implemented tools
([`pi_tool()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool.md)),
slash commands
([`pi_command()`](https://rgenomicsetl.github.io/piknit/reference/pi_command.md)),
and system-prompt sections into one `pi_extension` object. An extension
can be:

1.  Attached to a durable host via `pi_durable_start(extensions = ext)`.

2.  Served to the Pi CLI (`pi -e`) over `ducknng` NNG via
    [`pi_extension_write_shim()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_write_shim.md) +
    [`pi_extension_serve()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_serve.md).

## Usage

``` r
pi_extension(
  name,
  tools = list(),
  commands = list(),
  sections = list(),
  description = "",
  envir = new.env(parent = emptyenv()),
  worker = NULL,
  timeout = 60
)
```

## Arguments

- name:

  Extension name (a single non-empty string).

- tools:

  A
  [`pi_tool()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool.md)
  or list of
  [`pi_tool()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool.md)
  objects.

- commands:

  A
  [`pi_command()`](https://rgenomicsetl.github.io/piknit/reference/pi_command.md)
  or list of
  [`pi_command()`](https://rgenomicsetl.github.io/piknit/reference/pi_command.md)
  objects.

- sections:

  Named character vector or named list of system-prompt section strings.

- description:

  Optional extension description.

- envir:

  Scoped state environment owned by this extension (default: a fresh
  empty environment). Tools and commands can store shared state in
  `ext$envir` without touching `.GlobalEnv`.

- worker:

  Optional execution strategy for tool calls (separating *what* runs
  from *how* it runs): `NULL` (default, inherits
  `getOption("piknit.worker", "local")`), `"local"` (in-process),
  `"subprocess"` (isolated `Rscript` via `processx` with hard wall
  timeout), or any runner `function(fn, params, timeout)` (e.g.
  delegating to
  [`mirai::daemons()`](https://mirai.r-lib.org/reference/daemons.html)
  or `future::future()`).

- timeout:

  Per-call wall-clock timeout in seconds (default `60`).

## Value

A `pi_extension` object.
