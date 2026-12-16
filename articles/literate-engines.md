# Literate Programming with Pi

## Documents as integration tests

When documentation executes live, stale claims fail the build. `piknit`
registers two `knitr` engines on load:

- **`{pi}`** sends the chunk body to Pi, prints the exact command
  executed, fails the render on any non-zero exit, and weaves the reply
  in as a blockquote.
- **`{pish}`** runs a shell command fail-loud and syntax-highlights JSON
  stdout automatically.

## Fail-loud shell checks (`{pish}`)

``` sh
pi auth check --provider openai-codex --json --no-refresh
```

``` json
{"status":"ready","provider":"openai-codex","authType":"oauth"}
```

## Live agent chunks (`{pi}`)

``` sh
'pi' --model 'openai-codex/gpt-5.6-sol' --no-session -p \
  "$(printf %s \
    'In one sentence, why does executing documentation during ' \
    'builds prevent drift?')"
```

> Executing documentation during builds catches examples that no longer
> match the software’s actual behavior.

## Scripting API

The knitr engines are thin wrappers around three R functions:

### One-shot turns (`pi_run`)

``` r

pi_run("Name two advantages of DuckDB for local analytics in one short sentence.")
#> DuckDB offers fast in-process analytics and direct querying of formats like Parquet.
```

### Passing files and images (`files = ...`)

Pi’s built-in `read` tool and `@file` syntax handle images and files
natively — `piknit` validates paths and forwards them as `@<path>`
arguments:

``` r

logo <- system.file("help", "figures", "logo.png", package = "piknit")
if (!nzchar(logo)) logo <- "../man/figures/logo.png"
pi_run(
  "Describe this R package hex sticker in one concise sentence.",
  files = logo
)
#> A hexagonal “piknit” sticker features colorful knitted blocks crossed by needles and yarn on a subtle grid background.
```

### Streaming over RPC (`pi_stream`)

``` r

deltas <- 0L
reply <- pi_stream(
  "In five words, define reproducible research.",
  on_delta = function(chunk) deltas <<- deltas + 1L
)
deltas
#> [1] 6
reply
#> Research others can independently reproduce.
```

### Multi-turn memory (`pi_session`)

``` r

s <- pi_session()
s$ask("Remember the sample ID SAMPLE-77. Reply with only: stored.")
#> Warning: No project session found with id 'piknit-1797454726-529702'; creating a new session with that id.
#> stored.
s$ask("What sample ID did I ask you to remember? Reply with the ID only.")
#> SAMPLE-77
```

## CLI maintenance from R

Mundane Pi maintenance stays one call away via
[`pi_cli()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md)
and its helpers
([`pi_list()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
[`pi_models()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
[`pi_install()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
[`pi_update()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md),
[`pi_auth_check()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md)):

``` r

pi_auth_check(provider = "openai-codex")
#> $status
#> [1] "ready"
#> 
#> $provider
#> [1] "openai-codex"
#> 
#> $authType
#> [1] "oauth"
head(pi_models("gpt-5.6"), 4)
#> [1] "provider      model          context  max-out  thinking  images"
#> [2] "openai        gpt-5.6-cyber  400K     128K     yes       yes   "
#> [3] "openai        gpt-5.6-luna   272K     128K     yes       yes   "
#> [4] "openai        gpt-5.6-sol    272K     128K     yes       yes   "
```
