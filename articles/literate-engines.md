# Literate Agent Engines: pi and pish

## Rendering as an integration test

`piknit` registers two `knitr` engines on load:

- **`{pish}`** runs a shell command *fail-loud*: any non-zero exit stops
  the render immediately, and valid JSON stdout is automatically
  syntax-highlighted as `json`.
- **`{pi}`** treats the chunk body as a prompt, runs a live Pi agent
  turn at render time, prints the exact command executed, and weaves the
  reply in as a blockquote.

## Fail-loud shell chunks with `{pish}`

Plain command output:

``` sh
uname -s
```

    Linux

JSON output is detected and fenced as `json`:

``` sh
pi auth check --provider openai-codex --json --no-refresh
```

## Live agent chunks with `{pi}`

When `pi` is available on `PATH`, a `{pi}` chunk runs live during
knitting:

``` sh
'pi' --model 'openai-codex/gpt-5.6-sol' --no-session -p \
  "$(printf %s \
    'In one sentence, why should documentation be executed ' \
    'during CI?')"
```

> *(pi not on PATH – not run in this environment)*

### Controlling extensions and sessions

Chunk options map directly onto
[`pi_run()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_run.md)
flags:

- `model` / `provider` / `thinking`: select model and reasoning budget
- `extension` and `no_extensions = TRUE`: isolate explicit CLI
  extensions
- `session`: share conversation memory across chunks via `--session-id`
- `dir`: set the project root that scopes Pi’s file tools

## Scripting API: `pi_run()`, `pi_stream()`, and `pi_session()`

The engines are thin wrappers around three R functions:

``` r

# One ephemeral turn returning a classed pi_reply
reply <- pi_run("Name two benefits of reproducible builds in one short sentence.")
reply
attr(reply, "model")
```

Multi-turn memory across calls with
[`pi_session()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_session.md):

``` r

s <- pi_session()
s$ask("Remember the token ALPHA-42. Reply only: stored.")
s$ask("What token did I just ask you to remember? Reply with the token only.")
```

## Choosing between CLI and durable backends

- Use **`pi_agent(backend = "durable")`** (see
  [`vignette("durable-backend")`](https://sounkou-bioinfo.github.io/piknit/articles/durable-backend.md))
  when you want idempotent chunk caching (`requestId`), crash/resume,
  parked R tools, and DuckDB-queryable transcripts.
- Use **`{pi}` /
  [`pi_run()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_run.md)
  /
  [`pi_session()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_session.md)**
  when a chunk needs existing `pi` CLI extensions (`-e`, `settings.json`
  packages), which `@earendil-works/pi-durable` does not load directly.
