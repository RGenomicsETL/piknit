#' Stream a live Pi agent turn as it happens
#'
#' Runs one agent turn over pi's JSON-RPC mode (`pi --mode rpc`) and delivers the
#' output *incrementally* as it is produced, instead of waiting for the whole
#' turn like [pi_run()]. Assistant text arrives as deltas (streamed to `on_delta`
#' by default), and every parsed event is available through `on_event` for
#' tool-call, thinking, or lifecycle handling. The turn ends on pi's `agent_end`
#' event. Needs the suggested packages \pkg{processx} and \pkg{jsonlite}.
#'
#' @inheritParams pi_run
#' @param on_delta Function called with each chunk of assistant text as it
#'   streams (default writes it to the console with [cat()]). `NULL` suppresses
#'   live output.
#' @param on_event Optional function called with every parsed JSON event (a
#'   named list), e.g. to react to `message_update` tool calls, `setStatus`, or
#'   `turn_end`.
#' @param on_ui Optional handler `function(request)` for interactive Pi
#'   extension UI dialogs (`confirm`, `select`, `input`, `editor`). Return a
#'   logical for `confirm`, a string for `select`/`input`/`editor`, or `NULL`
#'   to cancel. When `NULL`, uses `utils::askYesNo()`/`utils::menu()`/`readline()`
#'   in interactive R sessions, or replies `cancelled = TRUE` non-interactively
#'   so dialogs never stall.
#' @return A [pi_reply] with the full assistant text, accumulated from the deltas.
#' @seealso [pi_run()] for a simpler blocking turn.
#' @export
#' @examples
#' \dontrun{
#' # print the answer as it is typed
#' pi_stream("Explain content-addressed storage in two sentences.")
#' }
pi_stream <- function(prompt, model = NULL, provider = NULL, extension = NULL,
                      no_extensions = FALSE, session = NULL, thinking = NULL,
                      tools = NULL, exclude_tools = NULL, no_tools = FALSE,
                      no_builtin_tools = FALSE, skill = NULL, no_skills = FALSE,
                      no_mcp = FALSE, no_context_files = FALSE,
                      system_prompt = NULL, append_system_prompt = NULL,
                      session_dir = NULL, agent_dir = NULL, approve = NULL,
                      files = NULL, extra_args = character(), timeout = 300, dir = NULL,
                      on_delta = function(text) cat(text), on_event = NULL,
                      on_ui = NULL, pi_bin = .pi_bin()) {
  if (!requireNamespace("processx", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    stop("pi_stream() needs the 'processx' and 'jsonlite' packages.", call. = FALSE)
  }
  if (!is.null(dir)) {
    old <- setwd(dir)
    on.exit(setwd(old), add = TRUE)
  }
  model <- model %||% getOption("piknit.model")
  provider <- provider %||% getOption("piknit.provider")
  args <- c(
    "--mode", "rpc",
    .pi_cli_args(
      model = model, provider = provider, extension = extension,
      no_extensions = no_extensions, session = session, thinking = thinking,
      tools = tools, exclude_tools = exclude_tools, no_tools = no_tools,
      no_builtin_tools = no_builtin_tools, skill = skill, no_skills = no_skills,
      no_mcp = no_mcp, no_context_files = no_context_files,
      system_prompt = system_prompt, append_system_prompt = append_system_prompt,
      session_dir = session_dir, agent_dir = agent_dir, approve = approve,
      files = files, extra_args = extra_args, quote = FALSE
    )
  )

  proc <- processx::process$new(pi_bin, args, stdin = "|", stdout = "|", stderr = "|")
  on.exit(if (proc$is_alive()) proc$kill(), add = TRUE)
  proc$write_input(paste0(
    jsonlite::toJSON(list(type = "prompt", message = prompt), auto_unbox = TRUE), "\n"))

  text <- character(0)
  notices <- character(0)
  handled <- FALSE
  stream_error <- NULL
  deadline <- Sys.time() + timeout
  repeat {
    if (Sys.time() > deadline) break
    proc$poll_io(250)
    lines <- proc$read_output_lines()          # processx buffers partial lines across reads
    if (length(lines) == 0) {
      if (!proc$is_alive()) break
      next
    }
    done <- FALSE
    for (ln in lines) {
      if (!nzchar(trimws(ln))) next
      ev <- tryCatch(jsonlite::fromJSON(ln, simplifyVector = FALSE), error = function(e) NULL)
      if (is.null(ev)) next
      if (!is.null(on_event)) on_event(ev)
      if (identical(ev$type, "extension_ui_request")) {
        if (identical(ev$method, "notify") && is.character(ev$message) && length(ev$message) == 1L) {
          notices <- c(notices, ev$message)
        } else if (ev$method %in% c("confirm", "select", "input", "editor") && !is.null(ev$id)) {
          resp <- .pi_ui_response(ev, on_ui = on_ui)
          proc$write_input(paste0(jsonlite::toJSON(resp, auto_unbox = TRUE), "\n"))
        }
      }
      if (identical(ev$type, "response") && identical(ev$command, "prompt")) {
        if (isFALSE(ev$success)) {
          stop(ev$error %||% "pi rpc prompt failed", call. = FALSE)
        }
        if (identical(ev$data$disposition, "handled")) {
          handled <- TRUE
          done <- TRUE
          break
        }
      }
      if (identical(ev$type, "message_end") && identical(ev$message$stopReason, "error")) {
        stream_error <- ev$message$errorMessage %||% "Pi turn failed"
      }
      if (identical(ev$type, "message_update") &&
          identical(ev$assistantMessageEvent$type, "text_delta")) {
        d <- ev$assistantMessageEvent$delta
        if (!is.null(d)) {
          text <- c(text, d)
          if (!is.null(on_delta)) on_delta(d)
        }
      }
      if (identical(ev$type, "agent_settled") || identical(ev$type, "agent_end")) {
        done <- TRUE
        break
      }
    }
    if (done) break
  }
  err_out <- paste(proc$read_error_lines(), collapse = "\n")
  exit_code <- if (proc$is_alive()) { proc$kill(); 0L } else proc$get_exit_status()
  if (!is.null(stream_error)) stop(stream_error, call. = FALSE)
  if (!identical(exit_code, 0L) && length(text) == 0L && !handled) {
    stop("pi --mode rpc failed (exit ", exit_code, ")",
         if (nzchar(err_out)) paste0(":\n", err_out) else "", call. = FALSE)
  }
  full <- if (handled && length(text) == 0L) paste(notices, collapse = "\n") else paste(text, collapse = "")
  if (handled && length(text) == 0L && nzchar(full) && !is.null(on_delta)) on_delta(full)
  new_pi_reply(if (nzchar(full)) strsplit(full, "\n", fixed = TRUE)[[1]] else character(0),
               prompt = prompt, model = model)
}

.pi_ui_response <- function(ev, on_ui = NULL) {
  method <- ev$method
  id <- ev$id
  cancel <- list(type = "extension_ui_response", id = id, cancelled = TRUE)

  if (is.function(on_ui)) {
    ans <- tryCatch(on_ui(ev), error = function(e) NULL)
    if (is.null(ans) || (is.list(ans) && isTRUE(ans$cancelled))) return(cancel)
    if (identical(method, "confirm")) {
      val <- if (is.list(ans)) ans$confirmed else ans
      return(list(type = "extension_ui_response", id = id, confirmed = isTRUE(val)))
    }
    val <- if (is.list(ans)) ans$value else ans
    if (is.null(val) || length(val) == 0L || is.na(val[[1L]])) return(cancel)
    return(list(type = "extension_ui_response", id = id, value = as.character(val[[1L]])))
  }

  if (!interactive()) return(cancel)

  if (identical(method, "confirm")) {
    ans <- utils::askYesNo(ev$title %||% ev$message %||% "Confirm?")
    if (is.na(ans)) return(cancel)
    return(list(type = "extension_ui_response", id = id, confirmed = isTRUE(ans)))
  }
  if (identical(method, "select")) {
    opts <- as.character(unlist(ev$options %||% character(0), use.names = FALSE))
    if (length(opts) == 0L) return(cancel)
    idx <- utils::menu(opts, title = ev$title %||% "Select:")
    if (identical(idx, 0L)) return(cancel)
    return(list(type = "extension_ui_response", id = id, value = opts[[idx]]))
  }
  val <- readline(paste0(ev$title %||% "Input", ": "))
  if (!nzchar(val)) return(cancel)
  list(type = "extension_ui_response", id = id, value = val)
}
