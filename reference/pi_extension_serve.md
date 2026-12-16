# Serve an R-authored Pi extension over ducknng NNG

Opens a `ducknng` NNG `rep` listener in R via `Rducknng`, dispatches
incoming tool and slash-command requests with
[`pi_extension_dispatch()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_dispatch.md),
and replies with JSON. Pair with
[`pi_extension_write_shim()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_write_shim.md)
to expose live R tools and slash commands directly to `pi -e`.

## Usage

``` r
pi_extension_serve(
  ext,
  listen = NULL,
  timeout_ms = 250L,
  max_requests = Inf,
  on_ready = NULL
)
```

## Arguments

- ext:

  A
  [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
  object.

- listen:

  Optional `ducknng` NNG listen URL (e.g. `"ipc:///tmp/ext.ipc"` or
  `"tcp://127.0.0.1:0"`). Defaults to a temporary `ipc://` socket.

- timeout_ms:

  Receive poll timeout in milliseconds (default `250L`).

- max_requests:

  Stop cleanly after handling this many requests (default `Inf` — run
  until interrupted).

- on_ready:

  Optional callback `function(url)` invoked as soon as the listener is
  bound.

## Value

Invisibly, the number of requests handled.
