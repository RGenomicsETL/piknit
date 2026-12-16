# Check the durable host toolchain

Reports whether each piece the durable backend needs is in place:
Node.js (\>= 22.19, which runs the host's TypeScript directly), the `pi`
CLI, `pi auth` credentials for `getOption("piknit.model")` (or
`getOption("piknit.provider")`), the 'Rducknng' client package, a local
ducknng extension binary, and the host's installed Node dependencies.

## Usage

``` r
pi_durable_doctor(dir = NULL)
```

## Arguments

- dir:

  Host directory to inspect. `NULL` uses the first of
  `getOption("piknit.durable.dir")`, the
  [`pi_durable_setup()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_setup.md)
  cache, and the copy shipped with piknit that has its Node dependencies
  installed.

## Value

A `pi_durable_doctor` data frame with columns `check`, `ok` (`NA` when a
check was skipped) and `detail`, and the inspected `dir` as an
attribute.

## Examples

``` r
if (FALSE) { # \dontrun{
pi_durable_doctor()
} # }
```
