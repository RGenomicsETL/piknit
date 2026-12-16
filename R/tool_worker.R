#' Index R tools by name
#'
#' @param ... Objects from [pi_tool()], or a single list of these objects.
#' @return A named list of validated tools.
#' @export
pi_tool_registry <- function(...) {
  tools <- list(...)
  if (length(tools) == 1L && !inherits(tools[[1L]], "pi_tool") &&
      is.list(tools[[1L]])) tools <- tools[[1L]]
  tools <- lapply(tools, function(tool) {
    if (!inherits(tool, "pi_tool")) {
      stop("Registry entries must be pi_tool objects.", call. = FALSE)
    }
    out <- pi_tool(tool$fn, tool$name, tool$description, tool$params, tool$replay)
    if (!is.null(tool$worker)) out$worker <- tool$worker
    if (!is.null(tool$timeout)) out$timeout <- tool$timeout
    out
  })
  tool_names <- vapply(tools, `[[`, character(1), "name")
  if (anyDuplicated(tool_names)) stop("Tool names must be unique.", call. = FALSE)
  names(tools) <- tool_names
  tools
}

#' Execute an R tool job
#'
#' @param registry Named tool list from [pi_tool_registry()].
#' @param job Job list with `name` and an `args` list of function arguments.
#' @return A list with `ok` and either `value` or `error`.
#' @export
pi_tool_dispatch <- function(registry, job) {
  tryCatch({
    if (!is.list(job)) stop("`job` must be a list.", call. = FALSE)
    .pi_durable_string(job$name, "job$name")
    if (!is.list(job$args)) stop("`job$args` must be a list.", call. = FALSE)
    tool <- registry[[job$name]]
    if (is.null(tool)) stop("Unknown R tool: ", job$name, call. = FALSE)
    val <- .pi_exec_fn(tool$fn, job$args, worker = tool$worker,
                       timeout = tool$timeout %||% 60)
    list(ok = TRUE, value = .pi_tool_value_wire(val))
  }, error = function(e) list(ok = FALSE, error = conditionMessage(e)))
}

#' Send a tool result to a parked durable call
#'
#' @param agent Durable agent with a `signal` method, or a signal function.
#' @param job Job list containing `taskId` and `callKey`.
#' @param result Result from [pi_tool_dispatch()].
#' @param signal_name Durable signal name.
#' @return The signal method's return value.
#' @export
pi_tool_reply <- function(agent, job, result,
                          signal_name = "piknit.r-tool-result") {
  .pi_durable_string(signal_name, "signal_name")
  if (!is.list(job)) stop("`job` must be a list.", call. = FALSE)
  .pi_durable_string(job$callKey, "job$callKey")
  if (!is.numeric(job$taskId) || length(job$taskId) != 1L ||
      !is.finite(job$taskId) || job$taskId < 0 ||
      job$taskId != floor(job$taskId)) {
    stop("`job$taskId` must be a nonnegative whole number.", call. = FALSE)
  }
  if (!is.list(result) || !is.logical(result$ok) || length(result$ok) != 1L ||
      is.na(result$ok)) stop("`result` must contain a logical `ok`.", call. = FALSE)
  if (!result$ok) .pi_durable_string(result$error, "result$error")
  signal <- if (is.function(agent)) agent else agent$signal
  if (!is.function(signal)) stop("`agent` must provide a signal function.", call. = FALSE)
  args <- list(signal_name, payload = result, task_id = job$taskId)
  if ("key" %in% names(formals(signal)) || "..." %in% names(formals(signal))) {
    args$key <- job$callKey
  } else {
    # Agents without a key argument route by task; retain the call key in the payload.
    args$payload$callKey <- job$callKey
  }
  do.call(signal, args)
}
