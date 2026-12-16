# Write a Pi CLI extension shim backed by an R ducknng server

Generates a self-contained TypeScript extension file that can be loaded
by `pi -e <path>`. Every registered tool and slash command forwards its
invocation over `ducknng` NNG to the R listener at `url` (started with
[`pi_extension_serve()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_serve.md)).

## Usage

``` r
pi_extension_write_shim(
  ext,
  url,
  path = tempfile(paste0("piknit-ext-", ext$name, "-"), fileext = ".ts"),
  node_dir = NULL,
  ducknng_path = NULL
)
```

## Arguments

- ext:

  A
  [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
  object.

- url:

  The `ducknng` NNG URL where
  [`pi_extension_serve()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_serve.md)
  listens (e.g. `"ipc:///tmp/piknit-ext.ipc"`).

- path:

  Output `.ts` file path.

- node_dir:

  Optional durable Node directory containing
  `node_modules/@duckdb/node-api`. Defaults to the active durable
  runtime.

- ducknng_path:

  Optional path to `ducknng.duckdb_extension`.

## Value

Invisibly, the normalized `path` to the written shim file.
