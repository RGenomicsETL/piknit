# Ask a Pi agent for a batch of replies

Each item uses a durable request id derived from the document, item
label, original prompt, and model. The durable host replays completed
requests on resubmission; this function keeps no local cache. Keep the
schema and agent settings fixed when resuming a batch, or use a
different document or prefix.

## Usage

``` r
pi_map(
  agent,
  prompts,
  schema = NULL,
  document = "batch",
  label_prefix = "item",
  concurrent = TRUE,
  ...
)
```

## Arguments

- agent:

  A Pi agent with an `ask()` method.

- prompts:

  Character vector of prompts.

- schema:

  Optional structured output schema.

- document:

  Document identifier for durable request ids.

- label_prefix:

  Prefix for item labels, followed by `-` and the item index.

- concurrent:

  When `TRUE` (default) and `agent` supports non-blocking
  `submit()`/`wait()`, submit all prompts upfront before waiting for
  results.

- ...:

  Arguments passed to `agent$submit()` / `agent$ask()`, including an
  optional `model`.

## Value

A list of
[pi_reply](https://sounkou-bioinfo.github.io/piknit/reference/pi_reply.md)
objects or structured results. Object schemas with scalar properties
produce a data frame, with `NA` for absent optional properties. Results
with unspecified extra properties remain a list.
