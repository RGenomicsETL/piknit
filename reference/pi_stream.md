# Stream a live Pi agent turn as it happens

Runs one agent turn over pi's JSON-RPC mode (`pi --mode rpc`) and
delivers the output *incrementally* as it is produced, instead of
waiting for the whole turn like
[`pi_run()`](https://rgenomicsetl.github.io/piknit/reference/pi_run.md).
Assistant text arrives as deltas (streamed to `on_delta` by default),
and every parsed event is available through `on_event` for tool-call,
thinking, or lifecycle handling. The turn ends on pi's `agent_end`
event. Needs the suggested packages processx and jsonlite.

## Usage

``` r
pi_stream(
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
  on_delta = function(text) cat(text),
  on_event = NULL,
  on_ui = NULL,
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
  [`pi_session()`](https://rgenomicsetl.github.io/piknit/reference/pi_session.md).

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

- on_delta:

  Function called with each chunk of assistant text as it streams
  (default writes it to the console with
  [`cat()`](https://rdrr.io/r/base/cat.html)). `NULL` suppresses live
  output.

- on_event:

  Optional function called with every parsed JSON event (a named list),
  e.g. to react to `message_update` tool calls, `setStatus`, or
  `turn_end`.

- on_ui:

  Optional handler `function(request)` for interactive Pi extension UI
  dialogs (`confirm`, `select`, `input`, `editor`). Return a logical for
  `confirm`, a string for `select`/`input`/`editor`, or `NULL` to
  cancel. When `NULL`, uses
  [`utils::askYesNo()`](https://rdrr.io/r/utils/askYesNo.html)/[`utils::menu()`](https://rdrr.io/r/utils/menu.html)/[`readline()`](https://rdrr.io/r/base/readline.html)
  in interactive R sessions, or replies `cancelled = TRUE`
  non-interactively so dialogs never stall.

- pi_bin:

  Path to the pi binary (default resolves `piknit.bin` / `PIKNIT_PI` /
  "pi").

## Value

A
[pi_reply](https://rgenomicsetl.github.io/piknit/reference/pi_reply.md)
with the full assistant text, accumulated from the deltas.

## See also

[`pi_run()`](https://rgenomicsetl.github.io/piknit/reference/pi_run.md)
for a simpler blocking turn.

## Examples

``` r
if (FALSE) { # \dontrun{
# print the answer as it is typed
pi_stream("Explain content-addressed storage in two sentences.")
} # }
```
