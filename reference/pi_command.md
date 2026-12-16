# Define a Pi slash command in R

Pairs an R function with a slash command name and description for use
inside
[`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md).
When invoked, `fn` receives a single character string containing any
arguments passed after the slash command.

## Usage

``` r
pi_command(fn, name, description = "")
```

## Arguments

- fn:

  R function accepting `(args)` (a single character string) and
  returning a character string or R object formatted as text.

- name:

  Slash command name (with or without leading `/`).

- description:

  Short description shown in Pi's command list.

## Value

A `pi_command` object.
