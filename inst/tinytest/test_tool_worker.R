library(tinytest)

increment <- pi_tool(function(x, by = 1) x + by, "increment", "Increment x")
fail <- pi_tool(function() stop("boom"), "fail", "Fail", replay = "unsafe")
registry <- pi_tool_registry(increment, fail)
expect_identical(names(registry), c("increment", "fail"))
expect_identical(registry$increment$fn, increment$fn)
expect_identical(registry$fail$replay, "unsafe")
expect_identical(pi_tool_registry(list(other = increment, fail)), registry)
expect_identical(pi_tool_registry(), setNames(list(), character()))
expect_identical(pi_tool_registry(list()), pi_tool_registry())
expect_error(pi_tool_registry(increment, increment), pattern = "unique")
expect_error(pi_tool_registry(list(1)), pattern = "pi_tool")
expect_error(pi_tool_registry(NULL), pattern = "pi_tool")
malformed <- increment
malformed$fn <- 1
expect_error(pi_tool_registry(malformed), pattern = "fn")
malformed <- increment
malformed$name <- ""
expect_error(pi_tool_registry(malformed), pattern = "name")

job <- list(name = "increment", args = list(x = 2, by = 3),
            taskId = 12, conversationId = 1, callKey = "12/call-1")
expect_identical(pi_tool_dispatch(registry, job), list(ok = TRUE, value = 5))
job$args <- list(x = 2)
expect_identical(pi_tool_dispatch(registry, job), list(ok = TRUE, value = 3))
expect_identical(pi_tool_dispatch(registry, list(name = "fail", args = list())),
                 list(ok = FALSE, error = "boom"))
expect_identical(pi_tool_dispatch(registry, list(name = "missing", args = list())),
                 list(ok = FALSE, error = "Unknown R tool: missing"))
expect_false(pi_tool_dispatch(registry, NULL)$ok)
expect_false(pi_tool_dispatch(registry, list(name = NA_character_, args = list()))$ok)
expect_false(pi_tool_dispatch(registry, list(name = "increment", args = 2))$ok)
expect_false(pi_tool_dispatch(registry, list(name = "increment", args = list()))$ok)
expect_false(pi_tool_dispatch(registry, list(name = "increment", args = list(nope = 1)))$ok)
null_tool <- pi_tool(function() NULL, "null", "Return NULL")
expect_identical(pi_tool_dispatch(pi_tool_registry(null_tool),
                                 list(name = "null", args = list())),
                 list(ok = TRUE, value = NULL))
value <- list(numbers = 1:3, nested = list(text = "hello"))
value_tool <- pi_tool(function() value, "value", "Return a list")
expect_identical(pi_tool_dispatch(pi_tool_registry(value_tool),
                                 list(name = "value", args = list()))$value, value)

sent <- NULL
agent <- new.env(parent = emptyenv())
agent$signal <- function(name, payload, task_id) {
  sent <<- list(name = name, payload = payload, task_id = task_id)
  "delivered"
}
result <- list(ok = TRUE, value = 3)
expect_identical(pi_tool_reply(agent, job, result), "delivered")
expect_identical(sent, list(name = "piknit.r-tool-result",
                           payload = c(result, list(callKey = job$callKey)),
                           task_id = job$taskId))
expect_identical(result, list(ok = TRUE, value = 3))
keyed_signal <- function(name, payload, task_id, key) {
  list(name = name, payload = payload, task_id = task_id, key = key)
}
expect_identical(pi_tool_reply(keyed_signal, job, result, "custom.result"),
                 list(name = "custom.result", payload = result,
                      task_id = job$taskId, key = job$callKey))
agent$signal <- keyed_signal
error <- list(ok = FALSE, error = "boom")
expect_identical(pi_tool_reply(agent, job, error)$payload, error)
variadic_signal <- function(...) list(...)
expect_identical(pi_tool_reply(variadic_signal, job, result)$key, job$callKey)
expect_error(pi_tool_reply(agent, job, result, ""), pattern = "signal_name")
expect_error(pi_tool_reply(agent, NULL, result), pattern = "job")
bad_job <- job
bad_job$callKey <- NULL
expect_error(pi_tool_reply(agent, bad_job, result), pattern = "callKey")
for (task_id in list(NULL, "12", NA_real_, Inf, -1, 1.5, c(1, 2))) {
  bad_job <- job
  bad_job$taskId <- task_id
  expect_error(pi_tool_reply(agent, bad_job, result), pattern = "taskId")
}
for (bad_result in list(NULL, list(), list(ok = NA), list(ok = 1),
                        list(ok = c(TRUE, FALSE)))) {
  expect_error(pi_tool_reply(agent, job, bad_result), pattern = "result")
}
expect_error(pi_tool_reply(agent, job, list(ok = FALSE)), pattern = "error")
expect_error(pi_tool_reply(list(), job, result), pattern = "signal")
expect_error(pi_tool_reply(function(...) stop("transport failed"), job, result),
             pattern = "transport failed")

requests <- list()
durable <- pi_agent(transport = function(method, params) {
  requests[[length(requests) + 1L]] <<- list(method = method, params = params)
  list(result = "delivered")
}, conversation_id = 1)
pi_tool_reply(durable, job, result)
expect_identical(requests[[1L]]$method, "signal")
expect_identical(requests[[1L]]$params$taskId, job$taskId)
expect_identical(requests[[1L]]$params$key, job$callKey)
expect_identical(requests[[1L]]$params$payload$ok, TRUE)
durable$close()
