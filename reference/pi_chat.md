# Interactive Pi chat REPL in the R console

Starts a conversational loop in the R console over a durable `pi_agent`,
streaming replies live via `on_delta = cat`. Slash lines (`/resume`,
`/r-ls`, `/compact`, or custom `pi_extension` commands) route to
`agent$slash()`. Type `/quit` or `/exit` (or send EOF) to leave the
loop.

## Usage

``` r
pi_chat(
  agent = NULL,
  model = getOption("piknit.model"),
  extensions = NULL,
  prompt = "pi> ",
  read_line = readline,
  on_delta = function(d) cat(d)
)
```

## Arguments

- agent:

  Optional existing `pi_agent`. When `NULL`, starts a local durable host
  via
  [`pi_durable_start()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_start.md)
  and stops it on exit.

- model:

  Default model as `"provider/id"` when `agent` is `NULL`.

- extensions:

  Optional
  [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
  or list of extensions when `agent` is `NULL`.

- prompt:

  Console prompt string (default `"pi> "`).

- read_line:

  Line-reading function (default
  [`readline()`](https://rdrr.io/r/base/readline.html)).

- on_delta:

  Streaming callback (default prints chunks with
  [`cat()`](https://rdrr.io/r/base/cat.html)).

## Value

Invisibly, the `pi_agent` used during the session.
