# Package index

## Agent & durable workflow

Unified agent client, durable host lifecycle, structured schemas,
batching, and R tools.

- [`pi_agent()`](https://rgenomicsetl.github.io/piknit/reference/pi_agent.md)
  : Open a Pi agent client

- [`pi_chat()`](https://rgenomicsetl.github.io/piknit/reference/pi_chat.md)
  : Interactive Pi chat REPL in the R console

- [`pi_durable_doctor()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_doctor.md)
  : Check the durable host toolchain

- [`pi_durable_setup()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_setup.md)
  : Install the durable host

- [`pi_durable_start()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_start.md)
  : Start a durable host

- [`pi_durable_stop()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_stop.md)
  : Stop a durable host

- [`pi_type_string()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)
  [`pi_type_number()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)
  [`pi_type_integer()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)
  [`pi_type_boolean()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)
  [`pi_type_enum()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)
  [`pi_type_array()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)
  [`pi_type_object()`](https://rgenomicsetl.github.io/piknit/reference/pi_schema.md)
  : Describe structured Pi output

- [`pi_map()`](https://rgenomicsetl.github.io/piknit/reference/pi_map.md)
  : Ask a Pi agent for a batch of replies

- [`pi_tool()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool.md)
  : Describe an R tool for a durable agent

- [`pi_tool_from_fn()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool_from_fn.md)
  :

  Build a `pi_tool` automatically from any R function

- [`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
  : Author a Pi extension in R

- [`pi_extension_workspace()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_workspace.md)
  : Built-in R session & closed-loop vision extension for Pi

- [`pi_image()`](https://rgenomicsetl.github.io/piknit/reference/pi_image.md)
  : Return a multimodal image block from an R tool

- [`pi_command()`](https://rgenomicsetl.github.io/piknit/reference/pi_command.md)
  : Define a Pi slash command in R

- [`pi_extension_dispatch()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_dispatch.md)
  : Dispatch one extension request in R

- [`pi_extension_write_shim()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_write_shim.md)
  : Write a Pi CLI extension shim backed by an R ducknng server

- [`pi_extension_serve()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_serve.md)
  : Serve an R-authored Pi extension over ducknng NNG

## One-shot CLI & knitr engines

Direct CLI turns, sessions, and fail-loud knitr engines.

- [`pi_run()`](https://rgenomicsetl.github.io/piknit/reference/pi_run.md)
  : Run one turn of a live Pi agent
- [`pi_session()`](https://rgenomicsetl.github.io/piknit/reference/pi_session.md)
  : Open a persistent Pi agent session
- [`print(`*`<pi_reply>`*`)`](https://rgenomicsetl.github.io/piknit/reference/pi_reply.md)
  [`as.character(`*`<pi_reply>`*`)`](https://rgenomicsetl.github.io/piknit/reference/pi_reply.md)
  : The reply from a Pi agent turn
- [`register_engines()`](https://rgenomicsetl.github.io/piknit/reference/register_engines.md)
  : Register piknit's knitr engines

## Pi CLI & slash commands

Slash command discovery and invocation, active state, and CLI
maintenance wrappers.

- [`pi_commands()`](https://rgenomicsetl.github.io/piknit/reference/pi_slash.md)
  [`pi_skills()`](https://rgenomicsetl.github.io/piknit/reference/pi_slash.md)
  [`pi_state()`](https://rgenomicsetl.github.io/piknit/reference/pi_slash.md)
  [`pi_slash()`](https://rgenomicsetl.github.io/piknit/reference/pi_slash.md)
  : List and invoke Pi slash commands, skills, and RPC state
- [`pi_cli()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md)
  [`pi_install()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md)
  [`pi_remove()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md)
  [`pi_update()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md)
  [`pi_list()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md)
  [`pi_models()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md)
  [`pi_auth_check()`](https://rgenomicsetl.github.io/piknit/reference/pi_cli.md)
  : Run a Pi CLI subcommand

## Low-level & compatibility helpers

Direct RPC streaming, transport/worker plumbing, and utilities.

- [`pi_stream()`](https://rgenomicsetl.github.io/piknit/reference/pi_stream.md)
  : Stream a live Pi agent turn as it happens
- [`pi_ask_structured()`](https://rgenomicsetl.github.io/piknit/reference/pi_ask_structured.md)
  : Ask a Pi agent for structured output
- [`pi_parse_structured()`](https://rgenomicsetl.github.io/piknit/reference/pi_parse_structured.md)
  : Parse and validate structured Pi output
- [`pi_durable_request_id()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_request_id.md)
  : Identify a durable document turn
- [`pi_durable_transport()`](https://rgenomicsetl.github.io/piknit/reference/pi_durable_transport.md)
  : Connect to a durable Pi host
- [`pi_tool_registry()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool_registry.md)
  : Index R tools by name
- [`pi_tool_dispatch()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool_dispatch.md)
  : Execute an R tool job
- [`pi_tool_reply()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool_reply.md)
  : Send a tool result to a parked durable call
- [`wrap_prompt()`](https://rgenomicsetl.github.io/piknit/reference/wrap_prompt.md)
  : Wrap a prompt onto short, runnable shell-string lines
- [`piknit`](https://rgenomicsetl.github.io/piknit/reference/piknit-package.md)
  [`piknit-package`](https://rgenomicsetl.github.io/piknit/reference/piknit-package.md)
  : piknit: embed the Pi coding agent in R
