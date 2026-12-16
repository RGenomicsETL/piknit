# Execute an R tool job

Execute an R tool job

## Usage

``` r
pi_tool_dispatch(registry, job)
```

## Arguments

- registry:

  Named tool list from
  [`pi_tool_registry()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool_registry.md).

- job:

  Job list with `name` and an `args` list of function arguments.

## Value

A list with `ok` and either `value` or `error`.
