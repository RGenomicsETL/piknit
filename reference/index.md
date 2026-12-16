# Package index

## Embed the agent in R

Drive a live Pi coding agent from R — one turn, a streaming turn, or a
session.

- [`pi_run()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_run.md)
  : Run one turn of a live Pi agent
- [`pi_stream()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_stream.md)
  : Stream a live Pi agent turn as it happens
- [`pi_session()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_session.md)
  : Open a persistent Pi agent session

## Durable backend

Idempotent turns, host lifecycle, and DuckDB-backed persistence over
pi-durable.

- [`pi_agent()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_agent.md)
  : Open a Pi agent client
- [`pi_durable_doctor()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_doctor.md)
  : Check the durable host toolchain
- [`pi_durable_setup()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_setup.md)
  : Install the durable host
- [`pi_durable_start()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_start.md)
  : Start a durable host
- [`pi_durable_stop()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_stop.md)
  : Stop a durable host
- [`pi_durable_request_id()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_request_id.md)
  : Identify a durable document turn
- [`pi_durable_transport()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_durable_transport.md)
  : Connect to a durable Pi host

## Structured output & durable batch

Schema-validated JSON extraction and resumable durable fan-out.

- [`pi_type_string()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md)
  [`pi_type_number()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md)
  [`pi_type_integer()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md)
  [`pi_type_boolean()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md)
  [`pi_type_enum()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md)
  [`pi_type_array()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md)
  [`pi_type_object()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_schema.md)
  : Describe structured Pi output
- [`pi_parse_structured()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_parse_structured.md)
  : Parse and validate structured Pi output
- [`pi_ask_structured()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_ask_structured.md)
  : Ask a Pi agent for structured output
- [`pi_map()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_map.md)
  : Ask a Pi agent for a batch of replies

## Parked R tools

Declare, register, dispatch, and signal results for R tools.

- [`pi_tool()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool.md)
  : Describe an R tool for a durable agent
- [`pi_tool_registry()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool_registry.md)
  : Index R tools by name
- [`pi_tool_dispatch()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool_dispatch.md)
  : Execute an R tool job
- [`pi_tool_reply()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool_reply.md)
  : Send a tool result to a parked durable call

## Pi CLI maintenance

Thin wrappers for installing extensions/skills, updating Pi, listing
models, and checking auth.

- [`pi_cli()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md)
  [`pi_install()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md)
  [`pi_remove()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md)
  [`pi_update()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md)
  [`pi_list()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md)
  [`pi_models()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md)
  [`pi_auth_check()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_cli.md)
  : Run a Pi CLI subcommand

## The reply object

The classed value an agent turn returns.

- [`print(`*`<pi_reply>`*`)`](https://sounkou-bioinfo.github.io/piknit/reference/pi_reply.md)
  [`as.character(`*`<pi_reply>`*`)`](https://sounkou-bioinfo.github.io/piknit/reference/pi_reply.md)
  : The reply from a Pi agent turn

## knitr engines

Run a live agent (and fail-loud commands) inside a rendered document.

- [`register_engines()`](https://sounkou-bioinfo.github.io/piknit/reference/register_engines.md)
  : Register piknit's knitr engines

## Utilities

- [`wrap_prompt()`](https://sounkou-bioinfo.github.io/piknit/reference/wrap_prompt.md)
  : Wrap a prompt onto short, runnable shell-string lines

## Package

- [`piknit`](https://sounkou-bioinfo.github.io/piknit/reference/piknit-package.md)
  [`piknit-package`](https://sounkou-bioinfo.github.io/piknit/reference/piknit-package.md)
  : piknit: embed the Pi coding agent in R
