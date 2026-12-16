#' Check the durable host toolchain
#'
#' Reports whether each piece the durable backend needs is in place: Node.js
#' (>= 22.19, which runs the host's TypeScript directly), the `pi` CLI, `pi
#' auth` credentials for `getOption("piknit.model")` (or
#' `getOption("piknit.provider")`), the 'Rducknng' client package, a local
#' ducknng extension binary, and the host's installed Node dependencies.
#'
#' @param dir Host directory to inspect. `NULL` uses the first of
#'   `getOption("piknit.durable.dir")`, the [pi_durable_setup()] cache, and the
#'   copy shipped with piknit that has its Node dependencies installed.
#' @return A `pi_durable_doctor` data frame with columns `check`, `ok` (`NA`
#'   when a check was skipped) and `detail`, and the inspected `dir` as an
#'   attribute.
#' @export
#' @examples
#' \dontrun{
#' pi_durable_doctor()
#' }
pi_durable_doctor <- function(dir = NULL) {
  dir <- .pi_durable_dir(dir)
  rows <- list()
  add <- function(check, ok, detail) {
    rows[[length(rows) + 1L]] <<- data.frame(check = check, ok = ok, detail = detail,
                                            stringsAsFactors = FALSE)
  }

  node <- unname(Sys.which("node"))
  version <- if (nzchar(node)) .pi_durable_node_version(node)
  add("node", !is.null(version) && version >= "22.19",
      if (is.null(version)) "not found on PATH"
      else paste0(version, if (version < "22.19") " (needs >= 22.19)", " at ", node))

  pi <- unname(Sys.which(.pi_bin()))
  add("pi", nzchar(pi), if (nzchar(pi)) pi else paste0("'", .pi_bin(), "' not found on PATH"))

  target <- if (!is.null(getOption("piknit.model"))) c("--model", getOption("piknit.model"))
            else if (!is.null(getOption("piknit.provider"))) c("--provider", getOption("piknit.provider"))
  if (!nzchar(pi)) {
    add("pi auth", NA, "skipped: pi not found")
  } else if (is.null(target)) {
    add("pi auth", NA, "skipped: set options(piknit.model = \"provider/id\")")
  } else {
    out <- suppressWarnings(system2(pi, c("auth", "check", target, "--json", "--no-refresh"),
                                    stdout = TRUE, stderr = TRUE))
    status <- regmatches(out, regexpr('"status"\\s*:\\s*"[a-z_]+"', out))
    status <- if (length(status)) sub('.*"([a-z_]+)"$', "\\1", status[[1L]]) else "unknown"
    add("pi auth", identical(status, "ready"), paste(target[[2L]], status))
  }

  has_rducknng <- requireNamespace("Rducknng", quietly = TRUE)
  add("Rducknng", has_rducknng,
      if (has_rducknng) as.character(utils::packageVersion("Rducknng")) else "package not installed")

  r_deps <- c("processx", "DBI", "jsonlite")
  missing_r <- r_deps[!vapply(r_deps, requireNamespace, logical(1), quietly = TRUE)]
  add("R deps", length(missing_r) == 0L,
      if (length(missing_r) == 0L) paste(r_deps, collapse = ", ")
      else paste0("missing: ", paste(missing_r, collapse = ", ")))

  extension_err <- NULL
  extension <- tryCatch(.pi_durable_extension(), error = function(e) {
    extension_err <<- conditionMessage(e)
    NULL
  })
  add("ducknng", !is.null(extension),
      extension %||% extension_err %||% "extension not found; set PIKNIT_DUCKNNG_EXTENSION")

  npm <- unname(Sys.which("npm"))
  add("npm", nzchar(npm), if (nzchar(npm)) npm else "not found on PATH (needed by pi_durable_setup())")

  ready <- .pi_durable_ready(dir)
  add("node deps", ready,
      if (ready) dir else paste0("not installed in ", dir, "; run pi_durable_setup()"))

  out <- do.call(rbind, rows)
  structure(out, dir = dir, class = c("pi_durable_doctor", "data.frame"))
}

#' @export
print.pi_durable_doctor <- function(x, ...) {
  mark <- ifelse(is.na(x$ok), "SKIP", ifelse(x$ok, " OK ", "FAIL"))
  cat("<pi_durable_doctor>", attr(x, "dir"), "\n")
  cat(sprintf("[%s] %-9s %s", mark, x$check, x$detail), sep = "\n")
  invisible(x)
}

#' Install the durable host
#'
#' Copies the durable host shipped with piknit (without `node_modules` or
#' tests) into a writable directory and installs its production Node
#' dependencies with `npm ci --omit=dev`, or `npm install --omit=dev` when no
#' lockfile is present. Rerunning refreshes the copy and dependencies.
#'
#' @param dir Destination directory; it becomes the host's project root.
#' @return The setup directory, invisibly.
#' @export
#' @examples
#' \dontrun{
#' dir <- pi_durable_setup()
#' pi_durable_doctor(dir)
#' }
pi_durable_setup <- function(dir = tools::R_user_dir("piknit", "cache")) {
  .pi_durable_string(dir, "dir")
  source <- system.file("node", "piknit-durable", package = "piknit")
  if (!nzchar(source)) stop("piknit does not ship the durable host sources.", call. = FALSE)

  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  dir <- normalizePath(dir, mustWork = TRUE)
  if (identical(dir, normalizePath(source))) stop("`dir` must differ from the shipped sources.", call. = FALSE)
  marker <- file.path(dir, ".piknit-durable-managed")
  existing <- list.files(dir, all.files = TRUE, no.. = TRUE)
  if (length(existing) > 0L && !file.exists(marker)) {
    stop("Refusing to overwrite non-empty directory `", dir,
         "` without a `.piknit-durable-managed` marker.", call. = FALSE)
  }
  npm <- unname(Sys.which("npm"))
  if (!nzchar(npm)) stop("pi_durable_setup() needs `npm` on the PATH.", call. = FALSE)
  files <- list.files(source, recursive = TRUE, all.files = TRUE, no.. = TRUE)
  files <- files[!sub("/.*", "", files) %in% c("node_modules", "test")]
  unlink(file.path(dir, "src"), recursive = TRUE)
  for (folder in unique(dirname(files))) dir.create(file.path(dir, folder), recursive = TRUE, showWarnings = FALSE)
  ok <- file.copy(file.path(source, files), file.path(dir, files), overwrite = TRUE)
  if (!all(ok)) stop("Could not copy ", files[!ok][[1L]], " to ", dir, call. = FALSE)
  writeLines("piknit-durable", marker)

  command <- if (file.exists(file.path(dir, "package-lock.json"))) "ci" else "install"
  old <- setwd(dir)
  on.exit(setwd(old), add = TRUE)
  status <- system2(npm, c(command, "--omit=dev", "--no-audit", "--no-fund"))
  if (!identical(status, 0L)) stop("`npm ", command, " --omit=dev` failed in ", dir, call. = FALSE)
  invisible(dir)
}

#' Start a durable host
#'
#' Spawns the durable Pi host (`node src/cli.ts`) as a background process and
#' waits until it serves on a ducknng endpoint. Model credentials are resolved
#' through `pi auth`. The host keeps its conversations in `db`, so a restarted
#' host resumes them.
#'
#' @param db DuckDB file holding the durable state.
#' @param model Default model as `"provider/id"`, or `NULL`.
#' @param listen ducknng URL to listen on. `NULL` uses an IPC socket next to `db`.
#' @param extension_path ducknng extension binary. `NULL` uses
#'   `PIKNIT_DUCKNNG_EXTENSION` or a known local build.
#' @param dir Host directory; see [pi_durable_doctor()].
#' @param timeout Seconds to wait for the host to listen.
#' @param tools Optional `pi_tool` or list of `pi_tool` objects from
#'   [pi_tool()]. Registered as proxy tools on the host so model tool calls
#'   bounce back and execute directly in your live R session.
#' @param extensions Optional [pi_extension()] or list of [pi_extension()]
#'   objects whose tools, system-prompt sections, and slash commands are
#'   registered on the host.
#' @param extra_args Further command-line arguments for the host, e.g.
#'   `"--faux"` for an offline echo model.
#' @return A `pi_durable_host` environment with fields `url`, `db`, `process`
#'   (a `processx::process`) and `log` (the host's stderr file), and methods
#'   `agent(...)`, which calls [pi_agent()] on this host, and `stop()`.
#' @export
#' @examples
#' \dontrun{
#' host <- pi_durable_start(model = "anthropic/claude-sonnet-5-5")
#' agent <- host$agent(document = "report.Rmd")
#' agent$ask("Summarize the results")
#' host$stop()
#' }
pi_durable_start <- function(db = tempfile("piknit-", fileext = ".duckdb"),
                             model = getOption("piknit.model"), listen = NULL,
                             extension_path = NULL, dir = NULL, timeout = 15,
                             tools = NULL, extensions = NULL, extra_args = character()) {
  .pi_durable_string(db, "db")
  if (!is.null(model)) {
    .pi_durable_string(model, "model")
    if (!grepl("^[^/]+/.+$", model)) stop("`model` must look like \"provider/id\".", call. = FALSE)
  }
  if (!is.null(listen)) .pi_durable_string(listen, "listen")
  if (!is.numeric(timeout) || length(timeout) != 1L || is.na(timeout) || timeout <= 0) {
    stop("`timeout` must be a positive number of seconds.", call. = FALSE)
  }
  if (!is.character(extra_args) || anyNA(extra_args)) {
    stop("`extra_args` must be a character vector.", call. = FALSE)
  }
  if (!requireNamespace("processx", quietly = TRUE)) {
    stop("pi_durable_start() needs the 'processx' package.", call. = FALSE)
  }
  dir <- .pi_durable_dir(dir)
  if (!.pi_durable_ready(dir)) {
    stop("The durable host is not installed in ", dir, "; run pi_durable_setup().", call. = FALSE)
  }
  extension <- .pi_durable_extension(extension_path)
  if (is.null(extension)) {
    stop("No ducknng extension found; supply `extension_path` or set PIKNIT_DUCKNNG_EXTENSION.",
         call. = FALSE)
  }
  node <- unname(Sys.which("node"))
  if (!nzchar(node)) stop("pi_durable_start() needs `node` on the PATH.", call. = FALSE)

  ext_tools <- list()
  ext_sections <- list()
  ext_commands <- list()
  if (!is.null(extensions)) {
    if (inherits(extensions, "pi_extension")) extensions <- list(extensions)
    if (!is.list(extensions)) stop("`extensions` must be a pi_extension or list of pi_extension objects.", call. = FALSE)
    for (ext in extensions) {
      if (!inherits(ext, "pi_extension")) stop("Every entry in `extensions` must be a pi_extension.", call. = FALSE)
      ext_tools <- c(ext_tools, unname(ext$tools))
      for (k in names(ext$sections)) ext_sections[[k]] <- ext$sections[[k]]
      for (k in names(ext$commands)) ext_commands[[k]] <- ext$commands[[k]]
    }
  }
  all_tools <- if (is.null(tools)) ext_tools else {
    c(if (inherits(tools, "pi_tool")) list(tools) else unname(tools), ext_tools)
  }
  tool_registry <- if (length(all_tools) == 0L) NULL else pi_tool_registry(all_tools)
  tools_file <- NULL
  if (!is.null(tool_registry)) {
    if (!requireNamespace("jsonlite", quietly = TRUE)) {
      stop("pi_durable_start(tools = ...) needs the 'jsonlite' package.", call. = FALSE)
    }
    tools_file <- tempfile("piknit-tools-", fileext = ".json")
    specs <- lapply(unname(tool_registry), function(t) {
      list(name = t$name, description = t$description, params = unclass(t$params), replay = t$replay)
    })
    writeLines(jsonlite::toJSON(specs, auto_unbox = TRUE, null = "null"), tools_file)
  }
  sections_file <- NULL
  if (length(ext_sections) > 0L) {
    if (!requireNamespace("jsonlite", quietly = TRUE)) {
      stop("pi_durable_start(extensions = ...) needs the 'jsonlite' package.", call. = FALSE)
    }
    sections_file <- tempfile("piknit-sections-", fileext = ".json")
    sec_specs <- lapply(names(ext_sections), function(k) list(key = k, text = ext_sections[[k]]))
    writeLines(jsonlite::toJSON(sec_specs, auto_unbox = TRUE, null = "null"), sections_file)
  }

  db <- normalizePath(db, mustWork = FALSE)
  locator <- tempfile("piknit-host-", fileext = ".url")
  log <- tempfile("piknit-host-", fileext = ".log")
  args <- c("src/cli.ts", "--db", db, "--locator", locator, "--extension", extension,
            "--pi-bin", .pi_bin(),
            if (!is.null(model)) c("--model", model),
            if (!is.null(listen)) c("--listen", listen),
            if (!is.null(tools_file)) c("--tools-json", tools_file),
            if (!is.null(sections_file)) c("--sections-json", sections_file),
            extra_args)
  process <- processx::process$new(node, args, wd = dir, stdout = NULL, stderr = log,
                                   cleanup = TRUE)
  deadline <- Sys.time() + timeout
  repeat {
    url <- if (file.exists(locator)) readLines(locator, n = 1L, warn = FALSE)
    if (length(url) == 1L && nzchar(url)) break
    if (!process$is_alive()) {
      stop("The durable host exited with status ", process$get_exit_status(), ": ",
           paste(.pi_durable_log(log), collapse = "\n"), call. = FALSE)
    }
    if (Sys.time() > deadline) {
      process$kill()
      stop("The durable host did not start within ", timeout, " seconds.", call. = FALSE)
    }
    Sys.sleep(0.05)
  }

  host <- new.env(parent = emptyenv())
  host$url <- url
  host$db <- db
  host$process <- process
  host$log <- log
  host$locator <- locator
  host$model <- model
  host$tools_file <- tools_file
  host$sections_file <- sections_file
  host$tools <- tool_registry
  host$commands <- if (length(ext_commands) > 0L) ext_commands else NULL
  host$agent <- function(...) {
    dots <- list(...)
    if (is.null(dots$model) && !is.null(host$model)) dots$model <- host$model
    if (is.null(dots$tools) && !is.null(host$tools)) dots$tools <- host$tools
    if (is.null(dots$commands) && !is.null(host$commands)) dots$commands <- host$commands
    do.call(pi_agent, c(list("durable", url = url), dots))
  }
  host$classify <- function(state, schema, model = host$model, details = FALSE) {
    ag <- host$agent(model = model)
    on.exit(ag$close(), add = TRUE)
    ag$classify(state = state, schema = schema, model = model, details = details)
  }
  host$sessions <- function(limit = 100L, cursor = NULL) {
    ag <- host$agent()
    on.exit(ag$close(), add = TRUE)
    ag$sessions(limit = limit, cursor = cursor)
  }
  host$resume <- function(session = NULL, ...) {
    ag <- host$agent(...)
    ag$resume(session)
  }
  host$stop <- function() pi_durable_stop(host)
  class(host) <- "pi_durable_host"
  host
}

#' Stop a durable host
#'
#' Asks the host to shut down (SIGTERM), so it finishes in-flight writes and
#' releases its endpoint, and kills it if it has not exited after five
#' seconds. Stopping an already stopped host does nothing. The database file
#' is kept.
#'
#' @param host A `pi_durable_host` from [pi_durable_start()].
#' @return `host`, invisibly.
#' @export
pi_durable_stop <- function(host) {
  if (!inherits(host, "pi_durable_host")) {
    stop("`host` must be a pi_durable_host.", call. = FALSE)
  }
  process <- host$process
  if (process$is_alive()) {
    if (.Platform$OS.type == "windows") process$kill() else process$signal(tools::SIGTERM)
    process$wait(5000)
    if (process$is_alive()) process$kill()
  }
  unlink(host$locator)
  if (!is.null(host$tools_file)) unlink(host$tools_file)
  if (!is.null(host$sections_file)) unlink(host$sections_file)
  invisible(host)
}

#' @export
print.pi_durable_host <- function(x, ...) {
  state <- if (x$process$is_alive()) paste("running, pid", x$process$get_pid()) else "stopped"
  cat("<pi_durable_host> ", x$url, " (", state, ")\n  db: ", x$db, "\n", sep = "")
  invisible(x)
}

.pi_durable_dir <- function(dir = NULL) {
  if (!is.null(dir)) {
    .pi_durable_string(dir, "dir")
    return(normalizePath(dir, mustWork = FALSE))
  }
  candidates <- c(getOption("piknit.durable.dir"), tools::R_user_dir("piknit", "cache"),
                  system.file("node", "piknit-durable", package = "piknit"))
  candidates <- candidates[nzchar(candidates) & file.exists(file.path(candidates, "src", "cli.ts"))]
  if (length(candidates) == 0L) return(normalizePath(tools::R_user_dir("piknit", "cache"), mustWork = FALSE))
  ready <- vapply(candidates, .pi_durable_ready, logical(1))
  normalizePath(if (any(ready)) candidates[ready][[1L]] else candidates[[1L]])
}

.pi_durable_ready <- function(dir) {
  all(file.exists(file.path(dir, c("src/cli.ts", "node_modules/@duckdb/node-api",
                                   "node_modules/@earendil-works/pi-durable"))))
}

# Mirrors resolveDucknngExtension(): explicit path, env var, then known local builds.
.pi_durable_extension <- function(path = NULL) {
  path <- path %||% Sys.getenv("PIKNIT_DUCKNNG_EXTENSION")
  if (nzchar(path)) {
    .pi_durable_string(path, "extension_path")
    if (!file.exists(path)) stop("ducknng extension does not exist: ", path, call. = FALSE)
    return(normalizePath(path))
  }
  build <- file.path("build", "release", "ducknng.duckdb_extension")
  candidates <- c(file.path("~", "pi-ducknng", "vendor", "ducknng", build),
                  file.path("~", "ducknng", build))
  found <- candidates[file.exists(candidates)]
  if (length(found)) normalizePath(found[[1L]]) else NULL
}

.pi_durable_node_version <- function(node) {
  out <- tryCatch(suppressWarnings(system2(node, "--version", stdout = TRUE, stderr = TRUE)),
                  error = function(e) character())
  version <- sub("^v", "", trimws(out[1L]))
  if (length(out) && grepl("^[0-9]+\\.[0-9]+", version)) numeric_version(version, strict = FALSE)
}

.pi_durable_log <- function(log) {
  lines <- if (file.exists(log)) readLines(log, warn = FALSE) else character()
  if (length(lines)) utils::tail(lines, 20L) else "no output"
}
