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
