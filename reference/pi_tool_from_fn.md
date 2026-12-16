# Build a `pi_tool` automatically from any R function

Derives a
[`pi_tool()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool.md)
and its
[`pi_type_object()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)
JSON Schema directly from an R function's
[`formals()`](https://rdrr.io/r/base/formals.html), default value types
(including [`match.arg()`](https://rdrr.io/r/base/match.arg.html)
character vectors as enums), and installed Rd documentation (when `fn`
belongs to a package namespace).

## Usage

``` r
pi_tool_from_fn(
  fn,
  name = NULL,
  description = NULL,
  replay = c("safe", "unsafe")
)
```

## Arguments

- fn:

  An R function (e.g.
  [`stats::median`](https://rdrr.io/r/stats/median.html) or a
  user-defined function).

- name:

  Optional tool name. Defaults to the symbol name of `fn` with package
  prefix stripped and dots replaced by underscores.

- description:

  Optional tool description. Defaults to the Rd `\title` when available,
  or `"Call R function <name>"`.

- replay:

  Replay policy (`"safe"` or `"unsafe"`).

## Value

A
[`pi_tool()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool.md)
object ready for
[`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
or
[`pi_durable_start()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_start.md).
