# Connect to a durable Pi host

Uses Rducknng's DuckDB connection and `ducknng_request()` for JSON
requests. Optional packages are checked only when this transport is
constructed. The returned function accepts a method name and a parameter
list. Its `close` method releases the local connection; it does not stop
the host.

## Usage

``` r
pi_durable_transport(url)
```

## Arguments

- url:

  ducknng endpoint, e.g. "ipc:///tmp/piknit.ipc".

## Value

A function `function(method, params)` returning a decoded result.
