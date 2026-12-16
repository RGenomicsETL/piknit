# Describe structured Pi output

Builds plain JSON Schema lists with class `pi_schema`. Object properties
are named arguments; all properties are required unless `.required`
selects a subset. Extra object properties are rejected by default.

## Usage

``` r
pi_type_string(description = NULL)

pi_type_number(description = NULL)

pi_type_integer(description = NULL)

pi_type_boolean(description = NULL)

pi_type_enum(values, description = NULL)

pi_type_array(items, description = NULL)

pi_type_object(
  ...,
  .description = NULL,
  .required = NULL,
  .additional_properties = FALSE
)
```

## Arguments

- description, .description:

  Optional description (a single string).

- values:

  Non-empty character, numeric, or logical vector of enum values.

- items:

  Schema for each array element.

- ...:

  Named property schemas.

- .required:

  Character vector of required property names, or `NULL` for all
  properties. Use [`character()`](https://rdrr.io/r/base/character.html)
  to make every property optional.

- .additional_properties:

  Whether to allow unspecified properties.

## Value

A `pi_schema` list.
