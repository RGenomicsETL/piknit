# Ask a Pi agent for structured output

Adds JSON Schema instructions to the prompt, then parses and validates
the reply. Validation errors are reported without an automatic retry.

## Usage

``` r
pi_ask_structured(agent, prompt, schema, request_id = NULL, ...)
```

## Arguments

- agent:

  A Pi agent with an `ask()` method.

- prompt:

  The user prompt (a single string).

- schema:

  A schema built with the `pi_type_*()` functions.

- request_id:

  Optional durable request id.

- ...:

  Additional arguments passed to `agent$ask()`.

## Value

The result of
[`pi_parse_structured()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_parse_structured.md).
