# Run a Pi CLI subcommand

Thin, fail-loud wrapper over the `pi` CLI for mundane maintenance tasks
(installing/removing extensions and skills, updating Pi, listing models,
and checking provider auth).

## Usage

``` r
pi_cli(args, dir = NULL, timeout = 300, pi_bin = .pi_bin())

pi_install(source, local = FALSE, ...)

pi_remove(source, local = FALSE, ...)

pi_update(target = NULL, ...)

pi_list(...)

pi_models(search = NULL, ...)

pi_auth_check(provider = NULL, model = NULL, no_refresh = TRUE, ...)
```

## Arguments

- args:

  Character vector of CLI arguments passed to `pi`.

- dir:

  Optional working directory (restored on exit).

- timeout:

  Seconds before the command is killed (default 300).

- pi_bin:

  Path to the `pi` binary (default resolves `piknit.bin` / `PIKNIT_PI` /
  `"pi"`).

- source:

  Extension or skill package source (npm, git URL, or local path).

- local:

  When `TRUE`, pass `-l` to install or remove in project-local settings.

- ...:

  Additional arguments forwarded to `pi_cli()`.

- target:

  Optional update target (`"self"`, `"pi"`, or a package source).

- search:

  Optional substring/pattern passed to `--list-models`.

- provider, model:

  Provider or model for `pi_auth_check()`.

- no_refresh:

  When `TRUE` (default), pass `--no-refresh` to `pi auth check`.

## Value

Character vector of output lines (or a parsed list for `pi_auth_check()`
when `jsonlite` is installed).
