#' Define a Pi slash command in R
#'
#' Pairs an R function with a slash command name and description for use inside
#' [pi_extension()]. When invoked, `fn` receives a single character string
#' containing any arguments passed after the slash command.
#'
#' @param fn R function accepting `(args)` (a single character string) and
#'   returning a character string or R object formatted as text.
#' @param name Slash command name (with or without leading `/`).
#' @param description Short description shown in Pi's command list.
#' @return A `pi_command` object.
#' @export
pi_command <- function(fn, name, description = "") {
  if (!is.function(fn)) stop("`fn` must be a function.", call. = FALSE)
  .pi_durable_string(name, "name")
  clean_name <- sub("^/+", "", trimws(name))
  if (!nzchar(clean_name)) stop("`name` must be a non-empty command name.", call. = FALSE)
  if (!is.character(description) || length(description) != 1L || is.na(description)) {
    stop("`description` must be a single string.", call. = FALSE)
  }
  structure(list(fn = fn, name = clean_name, description = description),
            class = "pi_command")
}

#' Author a Pi extension in R
#'
#' Bundles R-implemented tools ([pi_tool()]), slash commands ([pi_command()]),
#' and system-prompt sections into one `pi_extension` object. An extension can
#' be:
#' 1. Attached to a durable host via `pi_durable_start(extensions = ext)`.
#' 2. Served to the Pi CLI (`pi -e`) over `ducknng` NNG via
#'    [pi_extension_write_shim()] + [pi_extension_serve()].
#'
#' @param name Extension name (a single non-empty string).
#' @param tools A [pi_tool()] or list of [pi_tool()] objects.
#' @param commands A [pi_command()] or list of [pi_command()] objects.
#' @param sections Named character vector or named list of system-prompt
#'   section strings.
#' @param description Optional extension description.
#' @param envir Scoped state environment owned by this extension (default: a
#'   fresh empty environment). Tools and commands can store shared state in
#'   `ext$envir` without touching `.GlobalEnv`.
#' @param worker Optional execution strategy for tool calls (separating *what*
#'   runs from *how* it runs): `NULL` (default, inherits
#'   `getOption("piknit.worker", "local")`), `"local"` (in-process),
#'   `"subprocess"` (isolated `Rscript` via `processx` with hard wall timeout),
#'   or any runner `function(fn, params, timeout)` (e.g. delegating to
#'   `mirai::daemons()` or `future::future()`).
#' @param timeout Per-call wall-clock timeout in seconds (default `60`).
#' @return A `pi_extension` object.
#' @export
pi_extension <- function(name, tools = list(), commands = list(),
                         sections = list(), description = "",
                         envir = new.env(parent = emptyenv()),
                         worker = NULL,
                         timeout = 60) {
  .pi_durable_string(name, "name")
  if (!is.character(description) || length(description) != 1L || is.na(description)) {
    stop("`description` must be a single string.", call. = FALSE)
  }
  if (!is.environment(envir)) stop("`envir` must be an environment.", call. = FALSE)
  if (!is.null(worker) && !is.function(worker)) {
    worker <- match.arg(worker, c("local", "subprocess"))
  }
  if (!is.numeric(timeout) || length(timeout) != 1L || is.na(timeout) || timeout <= 0) {
    stop("`timeout` must be a positive number of seconds.", call. = FALSE)
  }
  if (inherits(tools, "pi_tool")) tools <- list(tools)
  if (!is.list(tools)) stop("`tools` must be a pi_tool or list of pi_tool objects.", call. = FALSE)
  tool_map <- list()
  for (tool in tools) {
    if (!inherits(tool, "pi_tool")) stop("Every entry in `tools` must be a pi_tool.", call. = FALSE)
    if (tool$name %in% names(tool_map)) stop("Duplicate tool name in extension: ", tool$name, call. = FALSE)
    tool$worker <- worker
    tool$timeout <- timeout
    tool_map[[tool$name]] <- tool
  }

  if (inherits(commands, "pi_command")) commands <- list(commands)
  if (!is.list(commands)) stop("`commands` must be a pi_command or list of pi_command objects.", call. = FALSE)
  cmd_map <- list()
  for (cmd in commands) {
    if (!inherits(cmd, "pi_command")) stop("Every entry in `commands` must be a pi_command.", call. = FALSE)
    if (cmd$name %in% names(cmd_map)) stop("Duplicate command name in extension: ", cmd$name, call. = FALSE)
    cmd_map[[cmd$name]] <- cmd
  }

  sec_map <- list()
  if (length(sections) > 0L) {
    if (is.character(sections)) sections <- as.list(sections)
    if (!is.list(sections) || is.null(names(sections)) || any(!nzchar(names(sections)))) {
      stop("`sections` must be a named character vector or named list of strings.", call. = FALSE)
    }
    for (key in names(sections)) {
      val <- sections[[key]]
      .pi_durable_string(val, paste0("sections[['", key, "']]"))
      sec_map[[key]] <- val
    }
  }

  structure(list(
    name = name,
    description = description,
    tools = tool_map,
    commands = cmd_map,
    sections = sec_map,
    envir = envir,
    worker = worker,
    timeout = timeout
  ), class = "pi_extension")
}

#' @export
print.pi_extension <- function(x, ...) {
  cat("<pi_extension:", x$name, ">\n", sep = "")
  if (nzchar(x$description)) cat("  ", x$description, "\n", sep = "")
  w_label <- if (is.null(x$worker)) "default (piknit.worker)" else if (is.function(x$worker)) "<custom runner>" else x$worker
  cat("  worker:   ", w_label, " (timeout ", x$timeout %||% 60, "s)\n", sep = "")
  cat("  tools:    ", if (length(x$tools)) paste(names(x$tools), collapse = ", ") else "(none)", "\n", sep = "")
  cat("  commands: ", if (length(x$commands)) paste0("/", names(x$commands), collapse = ", ") else "(none)", "\n", sep = "")
  cat("  sections: ", if (length(x$sections)) paste(names(x$sections), collapse = ", ") else "(none)", "\n", sep = "")
  invisible(x)
}

.pi_exec_fn <- function(fn, params = list(), worker = NULL, timeout = 60) {
  worker <- worker %||% getOption("piknit.worker", "local")
  timeout <- timeout %||% 60
  if (is.function(worker)) {
    return(worker(fn, params, timeout))
  }
  if (identical(worker, "local")) {
    if (is.finite(timeout)) {
      setTimeLimit(elapsed = timeout, transient = TRUE)
      on.exit(setTimeLimit(elapsed = Inf, transient = TRUE), add = TRUE)
    }
    return(do.call(fn, params))
  }
  if (identical(worker, "subprocess")) {
    if (!requireNamespace("processx", quietly = TRUE)) {
      stop("worker = \"subprocess\" needs the 'processx' package.", call. = FALSE)
    }
    in_rds <- tempfile("piknit-sub-in-", fileext = ".rds")
    out_rds <- tempfile("piknit-sub-out-", fileext = ".rds")
    on.exit(unlink(c(in_rds, out_rds), force = TRUE), add = TRUE)
    saveRDS(list(fn = fn, params = params), in_rds)
    expr <- paste(
      "req <- readRDS(commandArgs(TRUE)[1]);",
      "res <- tryCatch(list(ok = TRUE, value = do.call(req$fn, req$params)),",
      "error = function(e) list(ok = FALSE, error = conditionMessage(e)));",
      "saveRDS(res, commandArgs(TRUE)[2])"
    )
    rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
    run <- processx::run(rscript, c("--vanilla", "-e", expr, in_rds, out_rds),
                         timeout = timeout, error_on_status = FALSE)
    if (isTRUE(run$timeout)) {
      stop("Tool subprocess timed out after ", timeout, "s.", call. = FALSE)
    }
    if (!file.exists(out_rds)) {
      stop("Tool subprocess exited with status ", run$status,
           if (nzchar(run$stderr)) paste0(": ", trimws(run$stderr)) else "", call. = FALSE)
    }
    res <- readRDS(out_rds)
    if (!isTRUE(res$ok)) stop(res$error %||% "Tool subprocess failed", call. = FALSE)
    return(res$value)
  }
  stop("Unknown worker: ", worker, call. = FALSE)
}

.pi_extension_format_value <- function(value) {
  if (is.null(value)) return("")
  if (is.character(value)) return(paste(value, collapse = "\n"))
  if (is.atomic(value) && length(value) == 1L) return(as.character(value))
  if (requireNamespace("jsonlite", quietly = TRUE)) {
    return(as.character(jsonlite::toJSON(value, auto_unbox = TRUE, null = "null")))
  }
  paste(utils::capture.output(print(value)), collapse = "\n")
}

#' Dispatch one extension request in R
#'
#' Executes a single tool or slash-command request against a [pi_extension()],
#' catching R errors and returning a structured `list(ok, text, error)` payload.
#'
#' @param ext A [pi_extension()] object.
#' @param request Named list with `type` (`"tool"` or `"command"`), `name`, and
#'   either `params` (list, for tools) or `args` (string, for commands).
#' @return A named list with `ok` (logical), `text` (character), and `error`
#'   (character or `NULL`).
#' @export
pi_extension_dispatch <- function(ext, request) {
  if (!inherits(ext, "pi_extension")) stop("`ext` must be a pi_extension.", call. = FALSE)
  if (!is.list(request) || !is.character(request$type) || length(request$type) != 1L) {
    return(list(ok = FALSE, text = "", error = "Invalid extension request: missing `type`."))
  }
  type <- request$type
  name <- request$name
  if (!is.character(name) || length(name) != 1L || !nzchar(name)) {
    return(list(ok = FALSE, text = "", error = "Invalid extension request: missing `name`."))
  }

  if (identical(type, "tool")) {
    tool <- ext$tools[[name]]
    if (is.null(tool)) {
      return(list(ok = FALSE, text = "", error = paste0("Unknown R extension tool: ", name)))
    }
    params <- request$params %||% list()
    if (!is.list(params)) params <- as.list(params)
    return(tryCatch({
      val <- .pi_exec_fn(tool$fn, params, worker = tool$worker %||% ext$worker,
                         timeout = tool$timeout %||% ext$timeout)
      blocks <- .pi_content_blocks(val)
      if (!is.null(blocks)) {
        txt <- paste(vapply(Filter(function(b) identical(b$type, "text"), blocks),
                            `[[`, character(1), "text"), collapse = "\n")
        return(list(ok = TRUE, text = txt, content = blocks, error = NULL))
      }
      list(ok = TRUE, text = .pi_extension_format_value(val), error = NULL)
    }, error = function(e) {
      list(ok = FALSE, text = "", error = conditionMessage(e))
    }))
  }

  if (identical(type, "command")) {
    clean <- sub("^/+", "", trimws(name))
    cmd <- ext$commands[[clean]]
    if (is.null(cmd)) {
      return(list(ok = FALSE, text = "", error = paste0("Unknown R extension command: /", clean)))
    }
    args <- request$args %||% ""
    if (!is.character(args) || length(args) != 1L) args <- paste(as.character(args), collapse = " ")
    return(tryCatch({
      val <- if (length(formals(cmd$fn)) == 0L) cmd$fn() else cmd$fn(args)
      list(ok = TRUE, text = .pi_extension_format_value(val), error = NULL)
    }, error = function(e) {
      list(ok = FALSE, text = "", error = conditionMessage(e))
    }))
  }

  list(ok = FALSE, text = "", error = paste0("Unsupported extension request type: ", type))
}

#' Write a Pi CLI extension shim backed by an R ducknng server
#'
#' Generates a self-contained TypeScript extension file that can be loaded by
#' `pi -e <path>`. Every registered tool and slash command forwards its
#' invocation over `ducknng` NNG to the R listener at `url` (started with
#' [pi_extension_serve()]).
#'
#' @param ext A [pi_extension()] object.
#' @param url The `ducknng` NNG URL where [pi_extension_serve()] listens (e.g.
#'   `"ipc:///tmp/piknit-ext.ipc"`).
#' @param path Output `.ts` file path.
#' @param node_dir Optional durable Node directory containing
#'   `node_modules/@duckdb/node-api`. Defaults to the active durable runtime.
#' @param ducknng_path Optional path to `ducknng.duckdb_extension`.
#' @return Invisibly, the normalized `path` to the written shim file.
#' @export
pi_extension_write_shim <- function(ext, url,
                                    path = tempfile(paste0("piknit-ext-", ext$name, "-"), fileext = ".ts"),
                                    node_dir = NULL, ducknng_path = NULL) {
  if (!inherits(ext, "pi_extension")) stop("`ext` must be a pi_extension.", call. = FALSE)
  .pi_durable_string(url, "url")
  .pi_durable_string(path, "path")
  if (!requireNamespace("jsonlite", quietly = TRUE)) {
    stop("pi_extension_write_shim() needs the 'jsonlite' package.", call. = FALSE)
  }

  node_dir <- .pi_durable_dir(node_dir)
  duckdb_pkg <- file.path(node_dir, "node_modules", "@duckdb", "node-api", "lib", "index.js")
  if (!file.exists(duckdb_pkg)) {
    stop("Cannot find @duckdb/node-api in ", node_dir, "; run pi_durable_setup() first.", call. = FALSE)
  }
  ducknng_path <- .pi_durable_extension(ducknng_path)
  if (is.null(ducknng_path) || !nzchar(ducknng_path) || !file.exists(ducknng_path)) {
    stop("Cannot find ducknng.duckdb_extension; set PIKNIT_DUCKNNG_EXTENSION or pass `ducknng_path`.", call. = FALSE)
  }

  tool_specs <- lapply(unname(ext$tools), function(t) {
    params <- t$params
    if (!is.list(params) || is.null(params$type)) {
      params <- list(type = "object", properties = structure(list(), names = character(0)), required = list())
    }
    list(name = t$name, label = t$name, description = t$description, parameters = params)
  })
  cmd_specs <- lapply(unname(ext$commands), function(c) {
    list(name = c$name, description = c$description)
  })

  spec_json <- as.character(jsonlite::toJSON(list(
    name = ext$name,
    url = url,
    duckdbPkg = normalizePath(duckdb_pkg, winslash = "/", mustWork = TRUE),
    ducknngPath = normalizePath(ducknng_path, winslash = "/", mustWork = TRUE),
    tools = tool_specs,
    commands = cmd_specs
  ), auto_unbox = TRUE, null = "null", force = TRUE, pretty = TRUE))

  shim <- c(
    "// Generated by piknit::pi_extension_write_shim()",
    'import { createRequire } from "node:module";',
    paste0("const SPEC = ", spec_json, ";"),
    'const require = createRequire(import.meta.url);',
    'const { DuckDBInstance } = require(SPEC.duckdbPkg);',
    "",
    "let connPromise: Promise<any> | undefined;",
    "function getConnection(): Promise<any> {",
    "  if (!connPromise) {",
    "    connPromise = (async () => {",
    '      const inst = await DuckDBInstance.create(":memory:", { allow_unsigned_extensions: "true" });',
    "      const conn = await inst.connect();",
    "      await conn.run(`LOAD '${SPEC.ducknngPath.replaceAll(\"'\", \"''\")}'`);",
    "      return conn;",
    "    })();",
    "  }",
    "  return connPromise;",
    "}",
    "",
    "async function callR(payload: Record<string, unknown>): Promise<{ ok: boolean; text: string; error?: string | null }> {",
    "  const conn = await getConnection();",
    "  const reader = await conn.runAndReadAll(",
    '    "SELECT ok, error, payload FROM ducknng_request($url, encode($body), 300000, 0::UBIGINT)",',
    "    { url: SPEC.url, body: JSON.stringify(payload) }",
    "  );",
    "  const row = reader.getRowObjects()[0] as any;",
    '  if (!row || !row.ok) throw new Error(row?.error ?? "ducknng_request to R extension failed");',
    '  const raw = new TextDecoder("utf-8").decode(row.payload.bytes);',
    "  return JSON.parse(raw);",
    "}",
    "",
    "export default function piknitRExtension(pi: any): void {",
    "  for (const tool of SPEC.tools) {",
    "    pi.registerTool({",
    "      name: tool.name,",
    "      label: tool.label,",
    "      description: tool.description,",
    "      parameters: tool.parameters,",
    "      async execute(_toolCallId: string, params: unknown) {",
    '        const res = await callR({ type: "tool", name: tool.name, params: params ?? {} }) as any;',
    '        if (!res.ok) throw new Error(res.error ?? `R tool ${tool.name} failed`);',
    '        const content = Array.isArray(res.content) ? res.content : [{ type: "text", text: res.text ?? "" }];',
    "        return { content, details: res };",
    "      },",
    "    });",
    "  }",
    "  for (const cmd of SPEC.commands) {",
    "    pi.registerCommand(cmd.name, {",
    "      description: cmd.description,",
    "      async handler(args: string, ctx: any) {",
    '        const res = await callR({ type: "command", name: cmd.name, args: args ?? "" });',
    '        if (res.ok) ctx.ui.notify(res.text ?? "", "info");',
    '        else ctx.ui.notify(res.error ?? `R command /${cmd.name} failed`, "error");',
    "      },",
    "    });",
    "  }",
    "}"
  )

  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  writeLines(shim, path, useBytes = TRUE)
  invisible(normalizePath(path, winslash = "/", mustWork = TRUE))
}

#' Serve an R-authored Pi extension over ducknng NNG
#'
#' Opens a `ducknng` NNG `rep` listener in R via `Rducknng`, dispatches
#' incoming tool and slash-command requests with [pi_extension_dispatch()], and
#' replies with JSON. Pair with [pi_extension_write_shim()] to expose live R
#' tools and slash commands directly to `pi -e`.
#'
#' @param ext A [pi_extension()] object.
#' @param listen Optional `ducknng` NNG listen URL (e.g. `"ipc:///tmp/ext.ipc"`
#'   or `"tcp://127.0.0.1:0"`). Defaults to a temporary `ipc://` socket.
#' @param timeout_ms Receive poll timeout in milliseconds (default `250L`).
#' @param max_requests Stop cleanly after handling this many requests (default
#'   `Inf` — run until interrupted).
#' @param on_ready Optional callback `function(url)` invoked as soon as the
#'   listener is bound.
#' @return Invisibly, the number of requests handled.
#' @export
pi_extension_serve <- function(ext, listen = NULL, timeout_ms = 250L,
                               max_requests = Inf, on_ready = NULL) {
  if (!inherits(ext, "pi_extension")) stop("`ext` must be a pi_extension.", call. = FALSE)
  if (!requireNamespace("Rducknng", quietly = TRUE)) {
    stop("pi_extension_serve() needs the 'Rducknng' package.", call. = FALSE)
  }
  if (!requireNamespace("DBI", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    stop("pi_extension_serve() needs the 'DBI' and 'jsonlite' packages.", call. = FALSE)
  }

  temp_ipc <- NULL
  if (is.null(listen)) {
    temp_ipc <- tempfile("piknit-ext-", fileext = ".ipc")
    listen <- paste0("ipc://", temp_ipc)
  }
  .pi_durable_string(listen, "listen")

  con <- Rducknng::rducknng_connect()
  sock_id <- NULL
  on.exit({
    if (!is.null(sock_id)) {
      try(DBI::dbGetQuery(con, "SELECT * FROM (SELECT ducknng_close_socket(?::UBIGINT) AS s)",
                          params = list(sock_id)), silent = TRUE)
    }
    try(DBI::dbDisconnect(con, shutdown = TRUE), silent = TRUE)
    if (!is.null(temp_ipc) && file.exists(temp_ipc)) unlink(temp_ipc)
  }, add = TRUE)

  opened <- DBI::dbGetQuery(con, "SELECT s.* FROM (SELECT ducknng_open_socket('rep') AS s)")
  if (!isTRUE(opened$ok[[1L]])) stop(opened$error[[1L]] %||% "Failed to open ducknng rep socket", call. = FALSE)
  sock_id <- as.character(opened$socket_id[[1L]])

  bound <- DBI::dbGetQuery(
    con,
    "SELECT s.* FROM (SELECT ducknng_listen_socket(?::UBIGINT, ?, 16777216::UBIGINT, 0::UBIGINT) AS s)",
    params = list(sock_id, listen)
  )
  if (!isTRUE(bound$ok[[1L]])) stop(bound$error[[1L]] %||% "Failed to listen on ducknng socket", call. = FALSE)
  url <- if (!is.null(bound$url[[1L]]) && nzchar(bound$url[[1L]])) bound$url[[1L]] else listen
  if (is.function(on_ready)) on_ready(url)

  handled <- 0L
  while (handled < max_requests) {
    rec <- DBI::dbGetQuery(
      con,
      "SELECT s.* FROM (SELECT ducknng_recv_socket_raw(?::UBIGINT, ?::INTEGER) AS s)",
      params = list(sock_id, as.integer(timeout_ms))
    )
    if (!isTRUE(rec$ok[[1L]])) {
      if (identical(as.integer(rec$nng_error[[1L]]), 5L)) next
      stop(rec$error[[1L]] %||% "ducknng_recv_socket_raw failed", call. = FALSE)
    }
    req <- tryCatch(
      jsonlite::fromJSON(rawToChar(rec$payload[[1L]]), simplifyVector = FALSE),
      error = function(e) list(type = "", name = "")
    )
    res <- pi_extension_dispatch(ext, req)
    body <- as.character(jsonlite::toJSON(res, auto_unbox = TRUE, null = "null"))
    sent <- DBI::dbGetQuery(
      con,
      "SELECT s.* FROM (SELECT ducknng_send_socket_raw(?::UBIGINT, encode(?), 5000::INTEGER) AS s)",
      params = list(sock_id, body)
    )
    if (!isTRUE(sent$ok[[1L]])) stop(sent$error[[1L]] %||% "ducknng_send_socket_raw failed", call. = FALSE)
    handled <- handled + 1L
  }
  invisible(handled)
}

#' Return a multimodal image block from an R tool
#'
#' Encodes an image file (`png`, `jpg`/`jpeg`, `webp`, `gif`) as a base64
#' multimodal image block so vision-capable Pi models receive the rendered
#' image directly inside a tool result.
#'
#' @param path Path to an existing image file.
#' @param caption Optional text caption included alongside the image block.
#' @param mime_type Optional MIME type (inferred from `path` extension when
#'   `NULL`).
#' @return A `pi_image` object.
#' @export
pi_image <- function(path, caption = NULL, mime_type = NULL) {
  .pi_durable_string(path, "path")
  if (!file.exists(path)) stop("Image file does not exist: ", path, call. = FALSE)
  if (!requireNamespace("jsonlite", quietly = TRUE)) {
    stop("pi_image() needs the 'jsonlite' package for base64 encoding.", call. = FALSE)
  }
  if (is.null(mime_type)) {
    ext <- tolower(tools::file_ext(path))
    mime_type <- switch(ext,
      png = "image/png",
      jpg = "image/jpeg",
      jpeg = "image/jpeg",
      webp = "image/webp",
      gif = "image/gif",
      "image/png"
    )
  }
  .pi_durable_string(mime_type, "mime_type")
  raw_bytes <- readBin(path, what = "raw", n = file.info(path)$size)
  b64 <- gsub("\n", "", jsonlite::base64_enc(raw_bytes), fixed = TRUE)
  structure(list(
    type = "image",
    data = b64,
    mimeType = mime_type,
    path = normalizePath(path, winslash = "/", mustWork = TRUE),
    caption = caption
  ), class = "pi_image")
}

.pi_image_blocks <- function(img) {
  blocks <- list()
  if (is.character(img$caption) && length(img$caption) == 1L && nzchar(img$caption)) {
    blocks[[length(blocks) + 1L]] <- list(type = "text", text = img$caption)
  }
  blocks[[length(blocks) + 1L]] <- list(type = "image", data = img$data, mimeType = img$mimeType)
  blocks
}

.pi_content_blocks <- function(val) {
  if (inherits(val, "pi_image")) return(.pi_image_blocks(val))
  if (is.list(val) && length(val) > 0L && any(vapply(val, inherits, logical(1), "pi_image"))) {
    blocks <- list()
    for (item in val) {
      if (inherits(item, "pi_image")) {
        blocks <- c(blocks, .pi_image_blocks(item))
      } else if (!is.null(item)) {
        blocks[[length(blocks) + 1L]] <- list(type = "text", text = .pi_extension_format_value(item))
      }
    }
    return(blocks)
  }
  NULL
}

.pi_tool_value_wire <- function(val) {
  blocks <- .pi_content_blocks(val)
  if (!is.null(blocks)) return(list("__piknit_content" = blocks))
  val
}

.pi_env_summary <- function(envir) {
  objs <- ls(envir = envir, all.names = FALSE)
  if (length(objs) == 0L) return("(workspace is empty)")
  lines <- vapply(objs, function(nm) {
    obj <- get(nm, envir = envir, inherits = FALSE)
    cls <- paste(class(obj), collapse = "/")
    dims <- if (!is.null(dim(obj))) paste(dim(obj), collapse = "x") else as.character(length(obj))
    sprintf("%s: %s [%s]", nm, cls, dims)
  }, character(1))
  paste(lines, collapse = "\n")
}

#' Built-in R session & closed-loop vision extension for Pi
#'
#' Creates a ready-to-use [pi_extension()] that exposes a persistent R
#' workspace (`envir`) to Pi for context offloading (`r_ls`, `r_eval`) and
#' closed-loop visual inspection (`r_plot`, returning a [pi_image()] PNG block
#' directly to vision-capable models), plus a `/r-ls` slash command.
#'
#' @param envir Persistent R environment shared across tool calls (default: a
#'   fresh child of `globalenv()`). Pre-populate it with data frames or models
#'   before starting the host to offload large objects from the prompt window.
#' @param name Extension name (default `"r-session"`).
#' @param plot_dir Directory where `r_plot` saves rendered PNGs (default
#'   `tempdir()`).
#' @param max_chars Maximum output characters returned by `r_eval` before
#'   truncation (default `8000L`).
#' @param worker Optional execution strategy forwarded to [pi_extension()]
#'   (`NULL` inherits `getOption("piknit.worker", "local")`, `"local"`,
#'   `"subprocess"`, or a custom runner `function(fn, params, timeout)`).
#' @param timeout Per-call timeout in seconds forwarded to [pi_extension()].
#' @return A [pi_extension()] object (with `envir` and `plot_dir` attached as
#'   attributes).
#' @export
pi_extension_workspace <- function(envir = new.env(parent = globalenv()),
                                   name = "r-session",
                                   plot_dir = tempdir(),
                                   max_chars = 8000L,
                                   worker = NULL,
                                   timeout = 60) {
  if (!is.null(worker) && !is.function(worker)) {
    worker <- match.arg(worker, c("local", "subprocess"))
  }
  if (!is.environment(envir)) stop("`envir` must be an environment.", call. = FALSE)
  .pi_durable_string(name, "name")
  .pi_durable_string(plot_dir, "plot_dir")
  dir.create(plot_dir, recursive = TRUE, showWarnings = FALSE)
  plot_counter <- 0L

  t_ls <- pi_tool(
    fn = function() .pi_env_summary(envir),
    name = "r_ls",
    description = "List objects in the persistent R workspace with their class and dimensions.",
    params = pi_type_object()
  )

  t_eval <- pi_tool(
    fn = function(code) {
      .pi_durable_string(code, "code")
      exprs <- parse(text = code)
      val <- NULL
      printed <- utils::capture.output({
        for (e in exprs) {
          res <- withVisible(eval(e, envir = envir))
          val <- res$value
          if (res$visible) print(val)
        }
      })
      out <- paste(printed, collapse = "\n")
      if (!nzchar(out)) out <- paste0("OK (returned ", paste(class(val), collapse = "/"), ")")
      if (nchar(out) > max_chars) {
        out <- paste0(substr(out, 1L, max_chars), "\n... [truncated]")
      }
      out
    },
    name = "r_eval",
    description = "Evaluate R code in the persistent workspace. Assign objects to keep them in memory across turns.",
    params = pi_type_object(code = pi_type_string("R code to evaluate")),
    replay = "unsafe"
  )

  t_plot <- pi_tool(
    fn = function(code, filename = NULL, width = 720, height = 480, res = 110) {
      .pi_durable_string(code, "code")
      plot_counter <<- plot_counter + 1L
      fname <- if (is.character(filename) && length(filename) == 1L && nzchar(filename)) {
        basename(filename)
      } else {
        sprintf("r-plot-%02d.png", plot_counter)
      }
      if (!grepl("\\.png$", fname, ignore.case = TRUE)) fname <- paste0(fname, ".png")
      path <- file.path(plot_dir, fname)
      grDevices::png(filename = path, width = as.numeric(width), height = as.numeric(height), res = as.numeric(res))
      dev_id <- grDevices::dev.cur()
      on.exit(if (dev_id %in% grDevices::dev.list()) grDevices::dev.off(dev_id), add = TRUE)
      exprs <- parse(text = code)
      for (e in exprs) {
        res_ev <- withVisible(eval(e, envir = envir))
        if (res_ev$visible && inherits(res_ev$value, c("gg", "ggplot", "trellis"))) {
          print(res_ev$value)
        }
      }
      grDevices::dev.off(dev_id)
      pi_image(path, caption = paste0("Rendered R plot saved to ", path))
    },
    name = "r_plot",
    description = "Render an R plot (base R or ggplot2) to PNG in the persistent workspace and return the image for visual inspection.",
    params = pi_type_object(
      code = pi_type_string("R plotting code to execute"),
      filename = pi_type_string("Optional PNG filename"),
      width = pi_type_number("Image width in pixels (default 720)"),
      height = pi_type_number("Image height in pixels (default 480)"),
      .required = "code"
    ),
    replay = "unsafe"
  )

  c_ls <- pi_command(
    fn = function(args = "") .pi_env_summary(envir),
    name = "r-ls",
    description = "List objects in the persistent R workspace"
  )

  ext <- pi_extension(
    name = name,
    description = "Persistent R session for context offloading and closed-loop vision graphics.",
    tools = list(t_ls, t_eval, t_plot),
    commands = c_ls,
    sections = c(
      r_session = paste(
        "You have a persistent R session (`r_ls`, `r_eval`, `r_plot`).",
        "Keep large data frames and fitted models in R memory rather than printing raw rows.",
        "Use `r_plot` whenever visual inspection of distributions, residuals, or outliers helps."
      )
    ),
    envir = envir,
    worker = worker,
    timeout = timeout
  )
  attr(ext, "envir") <- envir
  attr(ext, "plot_dir") <- plot_dir
  ext
}

.pi_rd_text <- function(node) {
  if (is.character(node)) return(paste(node, collapse = ""))
  if (is.list(node)) return(paste(vapply(node, .pi_rd_text, character(1L)), collapse = ""))
  ""
}

.pi_rd_metadata <- function(fn_name, pkg) {
  db <- tryCatch(tools::Rd_db(pkg), error = function(e) NULL)
  if (is.null(db)) return(list(title = NULL, args = list()))
  rd <- NULL
  for (entry in db) {
    for (el in entry) {
      tag <- attr(el, "Rd_tag")
      if (identical(tag, "\\alias") || identical(tag, "\\name")) {
        if (identical(trimws(.pi_rd_text(el)), fn_name)) {
          rd <- entry
          break
        }
      }
    }
    if (!is.null(rd)) break
  }
  if (is.null(rd)) return(list(title = NULL, args = list()))
  title <- NULL
  arg_docs <- list()
  for (el in rd) {
    tag <- attr(el, "Rd_tag")
    if (identical(tag, "\\title") && is.null(title)) {
      title <- trimws(gsub("\\s+", " ", .pi_rd_text(el)))
    }
    if (identical(tag, "\\arguments")) {
      for (item in el) {
        if (identical(attr(item, "Rd_tag"), "\\item") && length(item) >= 2L) {
          nm_str <- trimws(.pi_rd_text(item[[1L]]))
          desc <- trimws(gsub("\\s+", " ", .pi_rd_text(item[[2L]])))
          for (nm in trimws(strsplit(nm_str, ",", fixed = TRUE)[[1L]])) {
            if (nzchar(nm)) arg_docs[[nm]] <- desc
          }
        }
      }
    }
  }
  list(title = title, args = arg_docs)
}

.pi_infer_param_schema <- function(default, missing_default, desc) {
  desc_clean <- if (is.character(desc) && length(desc) == 1L && nzchar(desc)) desc else NULL
  # Optional leading type hint in Rd description: "(numeric) ..."
  if (!is.null(desc_clean)) {
    m <- regexec("^\\((character|string|integer|numeric|double|logical|boolean|list)\\)\\s*", desc_clean, ignore.case = TRUE)
    hit <- regmatches(desc_clean, m)[[1L]]
    if (length(hit) >= 2L) {
      hint <- tolower(hit[2L])
      body <- trimws(substring(desc_clean, nchar(hit[1L]) + 1L))
      body <- if (nzchar(body)) body else desc_clean
      return(switch(hint,
        character = , string = pi_type_string(body),
        integer = pi_type_integer(body),
        numeric = , double = pi_type_number(body),
        logical = , boolean = pi_type_boolean(body),
        list = pi_type_object(.description = body)
      ))
    }
  }
  if (!missing_default) {
    val <- tryCatch(eval(default, envir = baseenv()), error = function(e) NULL)
    if (is.character(val) && length(val) > 1L) return(pi_type_enum(val, description = desc_clean))
    if (is.character(val) && length(val) == 1L) return(pi_type_string(desc_clean))
    if (is.integer(val) && length(val) == 1L) return(pi_type_integer(desc_clean))
    if (is.numeric(val) && length(val) == 1L) return(pi_type_number(desc_clean))
    if (is.logical(val) && length(val) == 1L) return(pi_type_boolean(desc_clean))
    if (is.numeric(val) && length(val) > 1L) return(pi_type_array(pi_type_number(), description = desc_clean))
    if (is.logical(val) && length(val) > 1L) return(pi_type_array(pi_type_boolean(), description = desc_clean))
  }
  pi_type_string(desc_clean)
}

#' Build a `pi_tool` automatically from any R function
#'
#' Derives a [pi_tool()] and its [pi_type_object()] JSON Schema directly from
#' an R function's `formals()`, default value types (including `match.arg()`
#' character vectors as enums), and installed Rd documentation (when `fn`
#' belongs to a package namespace).
#'
#' @param fn An R function (e.g. `stats::median` or a user-defined function).
#' @param name Optional tool name. Defaults to the symbol name of `fn` with
#'   package prefix stripped and dots replaced by underscores.
#' @param description Optional tool description. Defaults to the Rd `\title`
#'   when available, or `"Call R function <name>"`.
#' @param replay Replay policy (`"safe"` or `"unsafe"`).
#' @return A [pi_tool()] object ready for [pi_extension()] or
#'   [pi_durable_start()].
#' @export
pi_tool_from_fn <- function(fn, name = NULL, description = NULL,
                            replay = c("safe", "unsafe")) {
  if (!is.function(fn)) stop("`fn` must be a function.", call. = FALSE)
  replay <- match.arg(replay)
  raw_expr <- paste(deparse(substitute(fn)), collapse = "")
  orig_name <- sub("^.*::+", "", trimws(raw_expr))
  if (is.null(name)) {
    clean <- gsub("[^A-Za-z0-9_]+", "_", orig_name)
    clean <- sub("^_+", "", sub("_+$", "", clean))
    name <- if (nzchar(clean)) clean else "r_tool"
  }
  .pi_durable_string(name, "name")

  rd_meta <- list(title = NULL, args = list())
  fn_env <- environment(fn)
  if (is.environment(fn_env) && isNamespace(fn_env)) {
    pkg <- getNamespaceName(fn_env)
    rd_meta <- .pi_rd_metadata(orig_name, pkg)
  }

  if (is.null(description)) {
    description <- rd_meta$title %||% paste0("Call R function ", orig_name)
  }
  .pi_durable_string(description, "description")

  fmls <- formals(fn)
  props <- list()
  required <- character(0)
  for (arg_name in names(fmls)) {
    if (identical(arg_name, "...")) next
    is_missing <- identical(fmls[[arg_name]], quote(expr = ))
    if (is_missing) required <- c(required, arg_name)
    props[[arg_name]] <- .pi_infer_param_schema(
      if (is_missing) NULL else fmls[[arg_name]],
      is_missing,
      rd_meta$args[[arg_name]]
    )
  }
  params <- do.call(pi_type_object, c(props, list(.required = required)))
  pi_tool(fn = fn, name = name, description = description, params = params, replay = replay)
}
