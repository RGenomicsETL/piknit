# Structured Extraction and Resumable Batches

## Typed extraction with `pi_type_*()` and `pi_ask_structured()`

Declare the expected output shape with
[`pi_type_object()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md),
[`pi_type_string()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md),
[`pi_type_number()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md),
[`pi_type_integer()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md),
[`pi_type_boolean()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md),
[`pi_type_enum()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md),
and
[`pi_type_array()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md).
[`pi_ask_structured()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_ask_structured.md)
validates types, required fields, and enum membership before returning a
typed R object.

``` r

db <- tempfile("piknit-structured-", fileext = ".duckdb")
host <- pi_durable_start(db = db, model = "openai-codex/gpt-5.6-sol")
agent <- host$agent(document = "structured-and-batch.Rmd")

pkg_schema <- pi_type_object(
  package = pi_type_string("Package name"),
  category = pi_type_enum(c("data", "ml", "agent", "viz")),
  in_r = pi_type_boolean("Whether it is an R package")
)

res <- pi_ask_structured(
  agent,
  "Classify this tool: piknit embeds the Pi coding agent in R and knitr.",
  schema = pkg_schema,
  label = "classify-piknit"
)
str(res)
#> List of 3
#>  $ package : chr "piknit"
#>  $ category: chr "agent"
#>  $ in_r    : logi TRUE
```

## Resumable batch extraction with `pi_map()`

[`pi_map()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_map.md)
maps a vector of prompts across a durable agent with deterministic
per-item `requestId`s, returning a clean `data.frame` for object
schemas. Because each item is stored in DuckDB, re-running after an
interruption skips every already-completed row:

``` r

descriptions <- c(
  "ggplot2 implements the grammar of graphics for plotting in R.",
  "duckdb is an in-process analytical SQL database with an R client.",
  "piknit embeds the Pi coding agent in R and R Markdown."
)

df1 <- pi_map(
  agent,
  paste("Classify this tool:", descriptions),
  schema = pkg_schema,
  document = "structured-and-batch.Rmd",
  label_prefix = "pkg"
)
df1
#>   package category in_r
#> 1 ggplot2      viz TRUE
#> 2  duckdb     data TRUE
#> 3  piknit    agent TRUE

# Re-running the same batch replays all 3 rows from DuckDB with zero new model calls.
df2 <- pi_map(
  agent,
  paste("Classify this tool:", descriptions),
  schema = pkg_schema,
  document = "structured-and-batch.Rmd",
  label_prefix = "pkg"
)
identical(df1, df2)
#> [1] TRUE

agent$close()
pi_durable_stop(host)
unlink(c(db, paste0(db, ".wal")))
```
