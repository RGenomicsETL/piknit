# Send a tool result to a parked durable call

Send a tool result to a parked durable call

## Usage

``` r
pi_tool_reply(agent, job, result, signal_name = "piknit.r-tool-result")
```

## Arguments

- agent:

  Durable agent with a `signal` method, or a signal function.

- job:

  Job list containing `taskId` and `callKey`.

- result:

  Result from
  [`pi_tool_dispatch()`](https://sounkou-bioinfo.github.io/piknit/reference/pi_tool_dispatch.md).

- signal_name:

  Durable signal name.

## Value

The signal method's return value.
