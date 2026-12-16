# Run one turn of a live Pi agent

Spawns the Pi CLI in non-interactive print mode (`-p`) and returns its
reply as a character vector (one element per output line). This is the
primitive the `pi` knitr engine is built on; call it directly for
scripting.

## Usage

``` r
pi_run(
  prompt,
  model = NULL,
  provider = NULL,
  extension = NULL,
  no_extensions = FALSE,
  session = NULL,
  thinking = NULL,
  tools = NULL,
  exclude_tools = NULL,
  no_tools = FALSE,
  no_builtin_tools = FALSE,
  skill = NULL,
  no_skills = FALSE,
  no_mcp = FALSE,
  no_context_files = FALSE,
  system_prompt = NULL,
  append_system_prompt = NULL,
  session_dir = NULL,
  agent_dir = NULL,
  approve = NULL,
  files = NULL,
  extra_args = character(),
  timeout = 300,
  dir = NULL,
  pi_bin = .pi_bin()
)
```

## Arguments

- prompt:

  The user prompt (a single string).

- model:

  Model pattern or ID (supports `"provider/id"` and
  `"provider/id:thinking"`). Defaults to `getOption("piknit.model")`;
  when `NULL`, Pi uses its own configured default model.

- provider:

  Optional provider id. Defaults to `getOption("piknit.provider")`. In
  Pi, `--provider` requires `--model`.

- extension:

  Optional character vector of extension entrypoints, passed as repeated
  `-e` flags (e.g. a Pi coding-agent extension that exposes tools).

- no_extensions:

  When `TRUE`, disable extension discovery before loading explicit
  `extension` entrypoints.

- session:

  Optional session id. When set, turns that share the id share
  conversation memory (a persistent session across chunks); when `NULL`
  (default) the turn is ephemeral (`--no-session`). See
  [`pi_session()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_session.md).

- thinking:

  Optional thinking level (`"off"`, `"minimal"`, `"low"`, `"medium"`,
  `"high"`, `"xhigh"`, `"max"`).

- tools:

  Optional character vector of allowed tool names/patterns (`--tools`).

- exclude_tools:

  Optional character vector of denied tool names/patterns
  (`--exclude-tools`).

- no_tools:

  When `TRUE`, disable all tools (`--no-tools`).

- no_builtin_tools:

  When `TRUE`, disable built-in tools while keeping extension/custom
  tools (`--no-builtin-tools`).

- skill:

  Optional character vector of skill files/directories (`--skill`).

- no_skills:

  When `TRUE`, disable skill discovery (`--no-skills`).

- no_mcp:

  When `TRUE`, disable built-in MCP servers (`--no-mcp`).

- no_context_files:

  When `TRUE`, skip `AGENTS.md` / `CLAUDE.md` discovery
  (`--no-context-files`).

- system_prompt:

  Optional replacement system prompt (`--system-prompt`).

- append_system_prompt:

  Optional character vector appended to the system prompt
  (`--append-system-prompt`).

- session_dir:

  Optional directory for session storage (`--session-dir`).

- agent_dir:

  Optional config directory for settings/auth (`--agent-dir`).

- approve:

  Optional logical: `TRUE` passes `--approve`, `FALSE` passes
  `--no-approve`.

- files:

  Optional character vector of files to attach to the prompt (text or
  images), passed as Pi's positional `@path` arguments.

- extra_args:

  Optional character vector of additional raw CLI arguments.

- timeout:

  Seconds before the turn is killed (default 300).

- dir:

  Project root to start the agent in (its working directory). pi treats
  the working directory as the project root, so `dir` is what scopes the
  agent's file tools, and `extension`/skill/manifest paths are resolved
  relative to it. The working directory is restored afterwards. `NULL`
  (default) runs in the current directory.

- pi_bin:

  Path to the pi binary (default resolves `piknit.bin` / `PIKNIT_PI` /
  "pi").

## Value

A
[pi_reply](https://sounkou-bioinfo.github.io/piknit/reference/pi_reply.md)
— the agent's reply lines (a character vector with a plain-printing
method), carrying `prompt` and `model` as attributes. On spawn failure
the reply is the single line `"[pi unavailable]"`.

## See also

[`pi_session()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_session.md)
for multi-turn continuity.

## Examples

``` r
if (FALSE) { # \dontrun{
pi_run("List the files in this directory and summarize them.")
} # }
```
