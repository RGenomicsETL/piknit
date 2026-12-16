# Dispatch one extension request in R

Executes a single tool or slash-command request against a
[`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md),
catching R errors and returning a structured `list(ok, text, error)`
payload.

## Usage

``` r
pi_extension_dispatch(ext, request)
```

## Arguments

- ext:

  A
  [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
  object.

- request:

  Named list with `type` (`"tool"` or `"command"`), `name`, and either
  `params` (list, for tools) or `args` (string, for commands).

## Value

A named list with `ok` (logical), `text` (character), and `error`
(character or `NULL`).
