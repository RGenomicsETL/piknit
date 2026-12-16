# Describe an R tool for a durable agent

Keeps an R function together with its public tool schema and replay
policy. A safe tool may be replayed after interruption; an unsafe tool
requires the host to preserve its recorded result rather than repeat its
side effects.

## Usage

``` r
pi_tool(fn, name, description, params = list(), replay = c("safe", "unsafe"))
```

## Arguments

- fn:

  R function that implements the tool.

- name:

  Tool name (a single string).

- description:

  Tool description (a single string).

- params:

  Parameter schema as a list.

- replay:

  Replay policy, either "safe" or "unsafe".

## Value

A `pi_tool` specification containing the function and schema.
