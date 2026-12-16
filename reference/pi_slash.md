# List and invoke Pi slash commands, skills, and RPC state

Ergonomic wrappers over `pi --mode rpc` for discovering installed slash
commands (`pi_commands()`), listing installed skills (`pi_skills()`),
inspecting active Pi session state (`pi_state()`), and sending slash
commands (`pi_slash()`).

## Usage

``` r
pi_commands(
  source = NULL,
  pattern = NULL,
  dir = NULL,
  timeout = 30,
  pi_bin = .pi_bin()
)

pi_skills(pattern = NULL, ...)

pi_state(dir = NULL, model = NULL, timeout = 30, pi_bin = .pi_bin())

pi_slash(command, args = NULL, agent = NULL, on_delta = NULL, ...)
```

## Arguments

- source:

  Optional source filter for `pi_commands()`: one or more of
  `"extension"`, `"prompt"`, or `"skill"`.

- pattern:

  Optional case-insensitive regular expression matching command name or
  description.

- dir:

  Optional working directory.

- timeout:

  Timeout in seconds.

- pi_bin:

  Path to the `pi` binary.

- ...:

  Additional arguments forwarded to `pi_commands()`,
  [`pi_stream()`](https://rgenomicsetl.github.io/piknit/reference/pi_stream.md),
  or `agent$ask()`.

- model:

  Optional model ID.

- command:

  Slash command name with or without a leading `/` (e.g. `"cache"`,
  `"/ste-check"`, or `"skill:no-ghosts"`).

- args:

  Optional character vector of arguments appended to the slash command.

- agent:

  Optional `pi_agent` (durable or CLI) to send the slash command
  through. When `NULL`, sends via
  [`pi_stream()`](https://rgenomicsetl.github.io/piknit/reference/pi_stream.md)
  over `pi --mode rpc`, which handles both local extension commands and
  LLM-expanding prompt/skill commands.

- on_delta:

  Optional streaming callback for `pi_slash()`.

## Value

- `pi_commands()` and `pi_skills()`: a `data.frame` with columns
  `command`, `name`, `source`, `description`, and `path`.

- `pi_state()`: a named list describing the active model, thinking
  level, and compaction settings.

- `pi_slash()`: a
  [pi_reply](https://rgenomicsetl.github.io/piknit/reference/pi_reply.md)
  with the command output (extension notice text for local commands, or
  the assistant reply for prompt/skill commands).
