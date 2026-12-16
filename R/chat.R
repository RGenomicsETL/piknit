#' Interactive Pi chat REPL in the R console
#'
#' Starts a conversational loop in the R console over a durable `pi_agent`,
#' streaming replies live via `on_delta = cat`. Slash lines (`/resume`,
#' `/r-ls`, `/compact`, or custom `pi_extension` commands) route to
#' `agent$slash()`. Type `/quit` or `/exit` (or send EOF) to leave the loop.
#'
#' @param agent Optional existing `pi_agent`. When `NULL`, starts a local
#'   durable host via [pi_durable_start()] and stops it on exit.
#' @param model Default model as `"provider/id"` when `agent` is `NULL`.
#' @param extensions Optional [pi_extension()] or list of extensions when
#'   `agent` is `NULL`.
#' @param prompt Console prompt string (default `"pi> "`).
#' @param read_line Line-reading function (default [readline()]).
#' @param on_delta Streaming callback (default prints chunks with [cat()]).
#' @return Invisibly, the `pi_agent` used during the session.
#' @export
pi_chat <- function(agent = NULL, model = getOption("piknit.model"),
                    extensions = NULL, prompt = "pi> ",
                    read_line = readline, on_delta = function(d) cat(d)) {
  own_host <- NULL
  if (is.null(agent)) {
    own_host <- pi_durable_start(model = model, extensions = extensions)
    on.exit(pi_durable_stop(own_host), add = TRUE)
    agent <- own_host$agent(document = "console")
    on.exit(agent$close(), add = TRUE)
  }
  repeat {
    line <- tryCatch(read_line(prompt), interrupt = function(e) "")
    if (length(line) == 0L || is.na(line)) break
    trimmed <- trimws(line)
    if (!nzchar(trimmed)) next
    if (trimmed %in% c("/quit", "/exit")) break

    if (startsWith(trimmed, "/")) {
      parts <- strsplit(substring(trimmed, 2L), "\\s+", perl = TRUE)[[1L]]
      cmd <- parts[1L]
      rest <- if (length(parts) > 1L) paste(parts[-1L], collapse = " ") else NULL
      tryCatch({
        if (identical(cmd, "compact") && is.function(agent$compact)) {
          res <- agent$compact(rest)
          cat("Compaction scheduled (task ", res$taskId, ")\n", sep = "")
        } else if (identical(cmd, "reset") && is.function(agent$reset)) {
          agent$reset(rest)
          cat("Session context reset.\n")
        } else if (identical(cmd, "rename") && !is.null(rest) && is.function(agent$rename)) {
          agent$rename(rest)
          cat("Session renamed to ", rest, ".\n", sep = "")
        } else if (identical(cmd, "sessions") && is.function(agent$sessions)) {
          print(agent$sessions())
        } else if (is.function(agent$slash)) {
          out <- agent$slash(cmd, rest, on_delta = on_delta)
          if (!is.null(on_delta)) cat("\n") else cat(as.character(out), "\n", sep = "")
        } else {
          agent$ask(trimmed, on_delta = on_delta)
          if (!is.null(on_delta)) cat("\n")
        }
      }, error = function(e) message("Error: ", conditionMessage(e)))
      next
    }

    tryCatch({
      agent$ask(trimmed, on_delta = on_delta)
      if (!is.null(on_delta)) cat("\n")
    }, error = function(e) message("Error: ", conditionMessage(e)))
  }
  invisible(agent)
}
