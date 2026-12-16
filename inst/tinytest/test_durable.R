# Request ids cover every component and preserve component boundaries.
id <- pi_durable_request_id("report.Rmd", "summary", "hello", "model-a")
expect_identical(id, pi_durable_request_id("report.Rmd", "summary", "hello", "model-a"))
expect_true(is.character(id) && length(id) == 1L && nzchar(id))
expect_true(id != pi_durable_request_id("other.Rmd", "summary", "hello", "model-a"))
expect_true(id != pi_durable_request_id("report.Rmd", "other", "hello", "model-a"))
expect_true(id != pi_durable_request_id("report.Rmd", "summary", "goodbye", "model-a"))
expect_true(id != pi_durable_request_id("report.Rmd", "summary", "hello", "model-b"))
expect_true(id != pi_durable_request_id("report.Rmd", "summary", "hello"))
expect_true(pi_durable_request_id("ab", "c", "d") != pi_durable_request_id("a", "bc", "d"))
expect_error(pi_durable_request_id(NA_character_, "chunk", "hi"), pattern = "document")
expect_error(pi_durable_request_id("doc", character(), "hi"), pattern = "label")
expect_error(pi_durable_request_id("doc", "chunk", c("a", "b")), pattern = "prompt")
expect_error(pi_durable_request_id("doc", "chunk", "hi", 1), pattern = "model")

# Tools retain their R implementation and explicit replay policy.
fn <- function(x) x + 1
schema <- list(type = "object", properties = list(x = list(type = "number")))
tool <- pi_tool(fn, "increment", "Increment a number", schema)
expect_true(inherits(tool, "pi_tool"))
expect_identical(tool$fn, fn)
expect_equal(tool$fn(2), 3)
expect_identical(tool$params, schema)
expect_identical(tool$replay, "safe")
expect_identical(pi_tool(fn, "increment", "Increment", replay = "unsafe")$replay, "unsafe")
expect_error(pi_tool(1, "increment", "Increment"), pattern = "fn")
expect_error(pi_tool(fn, "", "Increment"), pattern = "name")
expect_error(pi_tool(fn, c("a", "b"), "Increment"), pattern = "name")
expect_error(pi_tool(fn, "increment", NA_character_), pattern = "description")
expect_error(pi_tool(fn, "increment", "Increment", params = 1), pattern = "params")
expect_error(pi_tool(fn, "increment", "Increment", replay = "sometimes"), pattern = "arg")

# A transport mock records the exact host methods and parameters.
calls <- list()
event_page <- 0L
mock <- function(method, params) {
  calls[[length(calls) + 1L]] <<- list(method = method, params = params)
  switch(method,
    submit = list(conversationId = params$conversationId %||% "conversation-1", submissionId = "submission-1"),
    wait = list(status = "completed", text = "hello\nworld", model = "returned-model"),
    events = {
      event_page <<- event_page + 1L
      if (event_page == 1L) list() else list(list(seq = 1L, type = "entry", entry = list(
        model = list(list(role = "assistant", content = list(list(type = "text", text = "hello")))))))
    },
    fork = list(conversationId = "conversation-2"),
    entries = list(items = list(list(id = 1L, text = "first"), list(id = 2L, text = "second")),
                   "next" = "next-page"),
    usage = list(input = 10L, output = 5L),
    signal = list(ok = TRUE),
    abort = list(ok = TRUE),
    close = NULL,
    stop("Unexpected method: ", method)
  )
}
agent <- pi_agent(backend = "durable", transport = mock, document = "report.Rmd",
                  label = "summary", model = "default-model", temperature = 0)
expect_true(inherits(agent, "pi_durable_agent"))
expect_equal(length(calls), 0L)
reply <- agent$ask("hello", request_id = "fixed-id", temperature = 0.5)
expect_true(inherits(reply, "pi_reply"))
expect_identical(as.character(reply), c("hello", "world"))
expect_identical(attr(reply, "prompt"), "hello")
expect_identical(attr(reply, "model"), "returned-model")
expect_identical(calls[[1]]$method, "submit")
expect_identical(calls[[1]]$params$requestId, "fixed-id")
expect_equal(calls[[1]]$params$temperature, 0.5)
expect_identical(calls[[2]], list(method = "wait", params = list(
  conversationId = "conversation-1", submissionId = "submission-1")))
expect_identical(agent$conversation_id, "conversation-1")
expect_identical(agent$submission_id, "submission-1")
invisible(agent$ask("hello", request_id = "fixed-id"))
expect_identical(calls[[3]]$params$requestId, "fixed-id")
expect_identical(calls[[3]]$params$conversationId, "conversation-1")
invisible(agent$ask("hello", label = "another", model = "override"))
expect_identical(calls[[5]]$params$requestId,
                 pi_durable_request_id("report.Rmd", "another", "hello", "override"))
expect_true(is.null(calls[[5]]$params$label))
expect_identical(calls[[5]]$params$model, "override")

# Forking changes the conversation used by subsequent calls.
expect_identical(agent$fork("entry-2"), agent)
expect_identical(tail(calls, 1)[[1]], list(method = "fork", params = list(
  conversationId = "conversation-1", atEntryId = "entry-2")))
expect_identical(agent$conversation_id, "conversation-2")
expect_true(is.null(agent$task_id))
rows <- agent$entries(limit = 2L, cursor = "page-1")
expect_true(is.data.frame(rows))
expect_identical(rows$id, c(1L, 2L))
expect_identical(rows$text, c("first", "second"))
expect_identical(attr(rows, "cursor"), "next-page")
expect_identical(tail(calls, 1)[[1]], list(method = "entries", params = list(
  conversationId = "conversation-2", limit = 2L, cursor = "page-1")))
usage <- agent$usage()
expect_true(is.data.frame(usage))
expect_identical(usage, data.frame(input = 10L, output = 5L))
expect_identical(tail(calls, 1)[[1]], list(method = "usage", params = list(conversationId = "conversation-2")))
expect_error(agent$entries(0), pattern = "limit")
expect_error(agent$entries(1.5), pattern = "limit")
expect_error(agent$entries(NA_real_), pattern = "limit")

# Streaming via ask(..., on_delta =) and stream() passes stream=TRUE to wait() and flushes reply.
deltas <- character()
reply <- agent$stream("stream this", on_delta = function(text) deltas <<- c(deltas, text),
                       request_id = "stream-id")
expect_identical(deltas, "hello\nworld")
expect_true(inherits(reply, "pi_reply"))
expect_identical(as.character(reply), c("hello", "world"))
expect_identical(tail(calls, 2)[[1]]$params$requestId, "stream-id")
expect_true(isTRUE(tail(calls, 1)[[1]]$params$stream))
expect_error(agent$stream("hi", on_delta = 1), pattern = "on_delta")

# Incremental live delta frames stream in order for both ask() and async wait().
live_step <- 0L
live_agent <- pi_agent(transport = function(method, params) {
  if (method == "submit") return(list(conversationId = 1L, submissionId = 1L))
  if (method == "wait") {
    live_step <<- live_step + 1L
    if (live_step == 1L) return(list(status = "delta", delta = "hel", seenText = "hel"))
    if (live_step == 2L) return(list(status = "delta", delta = "lo ", seenText = "hello "))
    return(list(status = "done", reply = "hello world"))
  }
  NULL
})
chunks <- character()
h_live <- live_agent$submit("say hello")
r_live <- live_agent$wait(h_live, on_delta = function(d) chunks <<- c(chunks, d))
expect_identical(chunks, c("hel", "lo ", "world"))
expect_identical(as.character(r_live), "hello world")
live_agent$close()

# Signal, steer, abort, and close preserve their dispatch contracts.
expect_identical(agent$signal("approved", list(ok = TRUE), task_id = "parked-task"), list(ok = TRUE))
expect_identical(tail(calls, 1)[[1]], list(method = "signal", params = list(
  conversationId = "conversation-2", taskId = "parked-task", name = "approved", payload = list(ok = TRUE))))
invisible(agent$steer("use a smaller sample", urgent = TRUE))
expect_identical(tail(calls, 1)[[1]]$params$name, "steer")
expect_identical(tail(calls, 1)[[1]]$params$payload, list(prompt = "use a smaller sample", urgent = TRUE))
invisible(agent$abort(reason = "done"))
expect_identical(tail(calls, 1)[[1]], list(method = "abort", params = list(
  conversationId = "conversation-2", taskId = NULL, reason = "done")))
expect_error(agent$signal("approved", 1), pattern = "payload")
expect_error(agent$ask(""), pattern = "prompt")
expect_error(agent$ask("hi", request_id = NA_character_), pattern = "request_id")
agent$close()
expect_identical(tail(calls, 1)[[1]], list(method = "close", params = list()))
n_calls <- length(calls)
agent$close()
expect_equal(length(calls), n_calls)
expect_error(agent$usage(), pattern = "closed")
expect_error(agent$ask("after close"), pattern = "closed")
expect_error(pi_agent(transport = 1), pattern = "transport")
expect_error(pi_agent(backend = "unknown"), pattern = "arg")

# Empty tables, nested entry payloads, and transport errors remain meaningful.
empty <- pi_agent(transport = function(method, params) {
  if (method == "entries") list(items = list()) else data.frame()
})
expect_identical(empty$entries(), data.frame())
expect_identical(empty$usage(), data.frame())
nested <- pi_agent(transport = function(method, params) {
  list(items = list(list(id = 1L, payload = list(text = "one")),
                    list(id = 2L, payload = list(text = "two"))))
})
expect_identical(nested$entries()$payload[[1]], list(text = "one"))
failed <- pi_agent(transport = function(method, params) {
  if (method == "submit") return(list(submissionId = "failed-submission"))
  list(status = "failed", error = "model unavailable")
})
expect_error(failed$ask("hi"), pattern = "model unavailable")
broken <- pi_agent(transport = function(method, params) stop("transport unavailable"))
expect_error(broken$ask("hi"), pattern = "transport unavailable")
expect_error(broken$entries(), pattern = "transport unavailable")

# Default transport dependencies are optional for custom clients.
if (!requireNamespace("Rducknng", quietly = TRUE)) {
  expect_error(pi_durable_transport("ipc:///tmp/piknit-test.ipc"), pattern = "Rducknng")
}
expect_error(pi_durable_transport(NA_character_), pattern = "url")

# Session control methods: configure, compact, reset, rename, sessions
seen_calls <- list()
ctrl_agent <- pi_agent("durable", conversation_id = 7L, transport = function(method, params = list()) {
  seen_calls[[length(seen_calls) + 1L]] <<- list(method = method, params = params)
  if (method == "configure") return(list(conversationId = 7L, model = list(provider = "p", modelId = "m2"), thinkingLevel = "high"))
  if (method == "compact") return(list(conversationId = 7L, taskId = 99L))
  if (method == "reset") return(list(conversationId = 7L, reset = TRUE))
  if (method == "rename") return(list(conversationId = 7L, name = params$name))
  if (method == "sessions") return(list(items = list(list(conversationId = 7L, name = "qc-run")), `next` = NULL))
  list()
})

cfg <- ctrl_agent$configure(model = "p/m2", thinking = "high", instructions = "be brief", max_turns = 5L)
expect_identical(ctrl_agent$model, "p/m2")
expect_identical(cfg$thinkingLevel, "high")

cmp <- ctrl_agent$compact("keep variant counts")
expect_identical(cmp$taskId, 99L)

rst <- ctrl_agent$reset("handoff note")
expect_true(isTRUE(rst$reset))

ren <- ctrl_agent$rename("qc-run")
expect_identical(ren$name, "qc-run")

sess <- ctrl_agent$sessions(limit = 10L)
expect_true(is.data.frame(sess))
expect_identical(sess$name, "qc-run")

# resume() by name, by ID, by NULL (latest), and via /resume slash command
res_agent <- pi_agent("durable", transport = function(method, params = list()) {
  if (method == "sessions") {
    return(list(items = list(
      list(conversationId = 2L, name = "first-run"),
      list(conversationId = 7L, name = "qc-run")
    ), `next` = NULL))
  }
  list()
})
res_agent$resume("first-run")
expect_equal(res_agent$conversation_id, 2)
res_agent$resume(7L)
expect_equal(res_agent$conversation_id, 7)
res_agent$resume()
expect_equal(res_agent$conversation_id, 7)
slash_res <- res_agent$slash("resume", "first-run")
expect_equal(res_agent$conversation_id, 2)
expect_true(grepl("Resumed session 2", as.character(slash_res), fixed = TRUE))
expect_error(res_agent$resume("nonexistent"), pattern = "Session not found")
res_agent$close()

ctrl_agent$close()
