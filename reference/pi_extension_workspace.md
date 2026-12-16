# Built-in R session & closed-loop vision extension for Pi

Creates a ready-to-use
[`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
that exposes a persistent R workspace (`envir`) to Pi for context
offloading (`r_ls`, `r_eval`) and closed-loop visual inspection
(`r_plot`, returning a
[`pi_image()`](https://rgenomicsetl.github.io/piknit/reference/pi_image.md)
PNG block directly to vision-capable models), plus a `/r-ls` slash
command.

## Usage

``` r
pi_extension_workspace(
  envir = new.env(parent = globalenv()),
  name = "r-session",
  plot_dir = tempdir(),
  max_chars = 8000L,
  worker = NULL,
  timeout = 60
)
```

## Arguments

- envir:

  Persistent R environment shared across tool calls (default: a fresh
  child of [`globalenv()`](https://rdrr.io/r/base/environment.html)).
  Pre-populate it with data frames or models before starting the host to
  offload large objects from the prompt window.

- name:

  Extension name (default `"r-session"`).

- plot_dir:

  Directory where `r_plot` saves rendered PNGs (default
  [`tempdir()`](https://rdrr.io/r/base/tempfile.html)).

- max_chars:

  Maximum output characters returned by `r_eval` before truncation
  (default `8000L`).

- worker:

  Optional execution strategy forwarded to
  [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
  (`NULL` inherits `getOption("piknit.worker", "local")`, `"local"`,
  `"subprocess"`, or a custom runner `function(fn, params, timeout)`).

- timeout:

  Per-call timeout in seconds forwarded to
  [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md).

## Value

A
[`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
object (with `envir` and `plot_dir` attached as attributes).
