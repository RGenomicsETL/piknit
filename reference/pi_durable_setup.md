# Install the durable host

Copies the durable host shipped with piknit (without `node_modules` or
tests) into a writable directory and installs its production Node
dependencies with `npm ci --omit=dev`, or `npm install --omit=dev` when
no lockfile is present. Rerunning refreshes the copy and dependencies.

## Usage

``` r
pi_durable_setup(dir = tools::R_user_dir("piknit", "cache"))
```

## Arguments

- dir:

  Destination directory; it becomes the host's project root.

## Value

The setup directory, invisibly.

## Examples

``` r
if (FALSE) { # \dontrun{
dir <- pi_durable_setup()
pi_durable_doctor(dir)
} # }
```
