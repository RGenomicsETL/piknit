# Stop a durable host

Asks the host to shut down (SIGTERM), so it finishes in-flight writes
and releases its endpoint, and kills it if it has not exited after five
seconds. Stopping an already stopped host does nothing. The database
file is kept.

## Usage

``` r
pi_durable_stop(host)
```

## Arguments

- host:

  A `pi_durable_host` from
  [`pi_durable_start()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_start.md).

## Value

`host`, invisibly.
