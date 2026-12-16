#' Run a Pi CLI subcommand
#'
#' Thin, fail-loud wrapper over the `pi` CLI for mundane maintenance tasks
#' (installing/removing extensions and skills, updating Pi, listing models, and
#' checking provider auth).
#'
#' @param args Character vector of CLI arguments passed to `pi`.
#' @param dir Optional working directory (restored on exit).
#' @param timeout Seconds before the command is killed (default 300).
#' @param pi_bin Path to the `pi` binary (default resolves `piknit.bin` /
#'   `PIKNIT_PI` / `"pi"`).
#' @param ... Additional arguments forwarded to `pi_cli()`.
#' @param source Extension or skill package source (npm, git URL, or local path).
#' @param local When `TRUE`, pass `-l` to install or remove in project-local settings.
#' @param target Optional update target (`"self"`, `"pi"`, or a package source).
#' @param search Optional substring/pattern passed to `--list-models`.
#' @param provider,model Provider or model for `pi_auth_check()`.
#' @param no_refresh When `TRUE` (default), pass `--no-refresh` to `pi auth check`.
#' @return Character vector of output lines (or a parsed list for
#'   `pi_auth_check()` when `jsonlite` is installed).
#' @name pi_cli
#' @export
pi_cli <- function(args, dir = NULL, timeout = 300, pi_bin = .pi_bin()) {
  if (!is.character(args)) stop("`args` must be a character vector.", call. = FALSE)
  if (!is.null(dir)) {
    old <- setwd(dir)
    on.exit(setwd(old), add = TRUE)
  }
  quoted <- vapply(args, shQuote, character(1), USE.NAMES = FALSE)
  out <- suppressWarnings(system2(pi_bin, quoted, stdout = TRUE, stderr = TRUE, timeout = timeout))
  status <- attr(out, "status", exact = TRUE)
  if (!is.null(status) && status != 0L) {
    stop("pi ", paste(args, collapse = " "), " failed (exit ", status, "):\n",
         paste(out, collapse = "\n"), call. = FALSE)
  }
  out
}

#' @rdname pi_cli
#' @export
pi_install <- function(source, local = FALSE, ...) {
  .pi_durable_string(source, "source")
  args <- c("install", source, if (isTRUE(local)) "-l")
  pi_cli(args, ...)
}

#' @rdname pi_cli
#' @export
pi_remove <- function(source, local = FALSE, ...) {
  .pi_durable_string(source, "source")
  args <- c("remove", source, if (isTRUE(local)) "-l")
  pi_cli(args, ...)
}

#' @rdname pi_cli
#' @export
pi_update <- function(target = NULL, ...) {
  if (!is.null(target)) .pi_durable_string(target, "target")
  pi_cli(c("update", target), ...)
}

#' @rdname pi_cli
#' @export
pi_list <- function(...) {
  pi_cli("list", ...)
}

#' @rdname pi_cli
#' @export
pi_models <- function(search = NULL, ...) {
  if (!is.null(search)) .pi_durable_string(search, "search")
  pi_cli(c("--list-models", search), ...)
}

#' @rdname pi_cli
#' @export
pi_auth_check <- function(provider = NULL, model = NULL, no_refresh = TRUE, ...) {
  if (is.null(provider) && is.null(model)) {
    stop("Specify `provider` or `model`.", call. = FALSE)
  }
  args <- c(
    "auth", "check", "--json",
    if (!is.null(provider)) c("--provider", provider),
    if (!is.null(model)) c("--model", model),
    if (isTRUE(no_refresh)) "--no-refresh"
  )
  out <- pi_cli(args, ...)
  if (requireNamespace("jsonlite", quietly = TRUE)) {
    return(jsonlite::fromJSON(paste(out, collapse = "\n"), simplifyVector = TRUE))
  }
  out
}

.pi_format_slash <- function(command, args = NULL) {
  .pi_durable_string(command, "command")
  cmd <- trimws(command)
  if (!startsWith(cmd, "/")) cmd <- paste0("/", cmd)
  if (is.null(args) || length(args) == 0L) return(cmd)
  if (!is.character(args)) stop("`args` must be a character vector or NULL.", call. = FALSE)
  rest <- paste(args[nzchar(args)], collapse = " ")
  if (nzchar(rest)) paste(cmd, rest) else cmd
}

.pi_rpc_query <- function(type, payload = list(), dir = NULL, model = NULL,
                          timeout = 30, pi_bin = .pi_bin()) {
  if (!requireNamespace("processx", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    stop("Pi RPC queries need the 'processx' and 'jsonlite' packages.", call. = FALSE)
  }
  if (!is.null(dir)) {
    old <- setwd(dir)
    on.exit(setwd(old), add = TRUE)
  }
  args <- c("--mode", "rpc", "--no-session",
            if (!is.null(model)) c("--model", model))
  proc <- processx::process$new(pi_bin, args, stdin = "|", stdout = "|", stderr = "|")
  on.exit(if (proc$is_alive()) proc$kill(), add = TRUE)

  req <- c(list(id = "1", type = type), payload)
  proc$write_input(paste0(jsonlite::toJSON(req, auto_unbox = TRUE), "\n"))

  deadline <- Sys.time() + timeout
  repeat {
    if (Sys.time() > deadline) {
      stop("Pi RPC `", type, "` timed out after ", timeout, "s.", call. = FALSE)
    }
    proc$poll_io(100)
    lines <- proc$read_output_lines()
    if (length(lines) == 0L) {
      if (!proc$is_alive()) break
      next
    }
    for (ln in lines) {
      if (!nzchar(trimws(ln))) next
      ev <- tryCatch(jsonlite::fromJSON(ln, simplifyVector = FALSE), error = function(e) NULL)
      if (is.null(ev)) next
      if (identical(ev$type, "response") && identical(ev$id, "1")) {
        if (isFALSE(ev$success)) {
          stop("Pi RPC `", type, "` failed: ", ev$error %||% "unknown error", call. = FALSE)
        }
        return(ev$data)
      }
    }
  }
  stop("Pi RPC `", type, "` closed without a response.", call. = FALSE)
}

#' List and invoke Pi slash commands, skills, and RPC state
#'
#' Ergonomic wrappers over `pi --mode rpc` for discovering installed slash
#' commands (`pi_commands()`), listing installed skills (`pi_skills()`),
#' inspecting active Pi session state (`pi_state()`), and sending slash
#' commands (`pi_slash()`).
#'
#' @param source Optional source filter for `pi_commands()`: one or more of
#'   `"extension"`, `"prompt"`, or `"skill"`.
#' @param pattern Optional case-insensitive regular expression matching command
#'   name or description.
#' @param command Slash command name with or without a leading `/` (e.g.
#'   `"cache"`, `"/ste-check"`, or `"skill:no-ghosts"`).
#' @param args Optional character vector of arguments appended to the slash
#'   command.
#' @param agent Optional `pi_agent` (durable or CLI) to send the slash command
#'   through. When `NULL`, sends via `pi_stream()` over `pi --mode rpc`, which
#'   handles both local extension commands and LLM-expanding prompt/skill
#'   commands.
#' @param on_delta Optional streaming callback for `pi_slash()`.
#' @param dir Optional working directory.
#' @param model Optional model ID.
#' @param timeout Timeout in seconds.
#' @param pi_bin Path to the `pi` binary.
#' @param ... Additional arguments forwarded to `pi_commands()`, `pi_stream()`,
#'   or `agent$ask()`.
#' @return
#' - `pi_commands()` and `pi_skills()`: a `data.frame` with columns `command`,
#'   `name`, `source`, `description`, and `path`.
#' - `pi_state()`: a named list describing the active model, thinking level,
#'   and compaction settings.
#' - `pi_slash()`: a [pi_reply] with the command output (extension notice text
#'   for local commands, or the assistant reply for prompt/skill commands).
#' @name pi_slash
#' @export
pi_commands <- function(source = NULL, pattern = NULL, dir = NULL,
                        timeout = 30, pi_bin = .pi_bin()) {
  data <- .pi_rpc_query("get_commands", dir = dir, timeout = timeout, pi_bin = pi_bin)
  cmds <- data$commands %||% list()
  if (length(cmds) == 0L) {
    return(data.frame(command = character(), name = character(),
                      source = character(), description = character(),
                      path = character(), stringsAsFactors = FALSE))
  }
  get_chr <- function(x, field) {
    val <- x[[field]]
    if (is.character(val) && length(val) == 1L) val else ""
  }
  df <- data.frame(
    command = paste0("/", vapply(cmds, get_chr, character(1), "name")),
    name = vapply(cmds, get_chr, character(1), "name"),
    source = vapply(cmds, get_chr, character(1), "source"),
    description = vapply(cmds, get_chr, character(1), "description"),
    path = vapply(cmds, function(x) {
      p <- x$sourceInfo$path
      if (is.character(p) && length(p) == 1L) p else ""
    }, character(1)),
    stringsAsFactors = FALSE
  )
  if (!is.null(source)) {
    if (!is.character(source)) stop("`source` must be a character vector.", call. = FALSE)
    df <- df[df$source %in% source, , drop = FALSE]
  }
  if (!is.null(pattern)) {
    .pi_durable_string(pattern, "pattern")
    keep <- grepl(pattern, df$command, ignore.case = TRUE) |
      grepl(pattern, df$description, ignore.case = TRUE)
    df <- df[keep, , drop = FALSE]
  }
  ord <- order(df$source, df$name)
  df <- df[ord, , drop = FALSE]
  rownames(df) <- NULL
  df
}

#' @rdname pi_slash
#' @export
pi_skills <- function(pattern = NULL, ...) {
  pi_commands(source = "skill", pattern = pattern, ...)
}

#' @rdname pi_slash
#' @export
pi_state <- function(dir = NULL, model = NULL, timeout = 30, pi_bin = .pi_bin()) {
  .pi_rpc_query("get_state", dir = dir, model = model, timeout = timeout, pi_bin = pi_bin)
}

#' @rdname pi_slash
#' @export
pi_slash <- function(command, args = NULL, agent = NULL, on_delta = NULL, ...) {
  msg <- .pi_format_slash(command, args)
  if (!is.null(agent)) {
    return(agent$ask(msg, on_delta = on_delta, ...))
  }
  pi_stream(msg, on_delta = on_delta, ...)
}
