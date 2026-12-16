# Parse and validate structured Pi output

Accepts raw JSON or a fenced JSON block, including a block surrounded by
prose. Validates types, required properties, extra properties, enums,
and array elements. JSON null does not satisfy the supported schema
types.

## Usage

``` r
pi_parse_structured(text, schema)
```

## Arguments

- text:

  Reply text, as character lines or a
  [pi_reply](https://sounkou-bioinfo.github.io/piknit/reference/pi_reply.md).

- schema:

  A schema built with
  [`pi_type_object()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md)
  or another type builder.

## Value

A named list for an object, an atomic vector for a homogeneous scalar
array, a list for other arrays, or a scalar value.
