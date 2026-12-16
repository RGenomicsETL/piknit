# Identify a durable document turn

Hashes the document, chunk label, prompt, and model with MD5. The same
inputs produce the same request id, so a rendered chunk can safely
resubmit a turn. This is an idempotency key, not a cryptographic
authentication token.

## Usage

``` r
pi_durable_request_id(document, label, prompt, model = NULL)
```

## Arguments

- document:

  Document path or identifier (a single string).

- label:

  Chunk label (a single string).

- prompt:

  The user prompt (a single string).

- model:

  Optional model pattern or ID.

## Value

A single request id string.
