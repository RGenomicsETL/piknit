#' Identify a durable document turn
#'
#' Hashes the document, chunk label, prompt, and model with MD5. The same inputs
#' produce the same request id, so a rendered chunk can safely resubmit a turn.
#' This is an idempotency key, not a cryptographic authentication token.
#'
#' @param document Document path or identifier (a single string).
#' @param label Chunk label (a single string).
#' @param prompt The user prompt (a single string).
#' @param model Optional model pattern or ID.
#' @return A single request id string.
#' @export
pi_durable_request_id <- function(document, label, prompt, model = NULL) {
  .pi_durable_string(document, "document")
  .pi_durable_string(label, "label")
  .pi_durable_string(prompt, "prompt")
  if (!is.null(model)) .pi_durable_string(model, "model")
  values <- lapply(list(document, label, prompt, model), function(x) {
    if (is.null(x)) NULL else enc2utf8(x)
  })
  path <- tempfile("piknit-request-")
  on.exit(unlink(path), add = TRUE)
  writeBin(serialize(values, NULL, version = 2), path)
  paste0("piknit-", unname(tools::md5sum(path)))
}

#' Describe an R tool for a durable agent
#'
#' Keeps an R function together with its public tool schema and replay policy.
#' A safe tool may be replayed after interruption; an unsafe tool requires the
#' host to preserve its recorded result rather than repeat its side effects.
#'
#' @param fn R function that implements the tool.
#' @param name Tool name (a single string).
#' @param description Tool description (a single string).
#' @param params Parameter schema as a list.
#' @param replay Replay policy, either "safe" or "unsafe".
#' @return A `pi_tool` specification containing the function and schema.
#' @export
pi_tool <- function(fn, name, description, params = list(),
                    replay = c("safe", "unsafe")) {
  if (!is.function(fn)) stop("`fn` must be a function.", call. = FALSE)
  .pi_durable_string(name, "name")
  .pi_durable_string(description, "description")
  if (!is.list(params)) stop("`params` must be a list.", call. = FALSE)
  replay <- match.arg(replay)
  structure(list(fn = fn, name = name, description = description,
                 params = params, replay = replay), class = "pi_tool")
}

#' Connect to a durable Pi host
#'
#' Uses Rducknng's DuckDB connection and `ducknng_request()` for JSON requests.
#' Optional packages are checked only when this transport is constructed.
#' The returned function accepts a method name and a parameter list. Its
#' `close` method releases the local connection; it does not stop the host.
#'
#' @param url ducknng endpoint, e.g. "ipc:///tmp/piknit.ipc".
#' @return A function `function(method, params)` returning a decoded result.
#' @export
pi_durable_transport <- function(url) {
  .pi_durable_string(url, "url")
  if (!requireNamespace("Rducknng", quietly = TRUE)) {
    stop("pi_durable_transport() needs the 'Rducknng' package; supply `transport` for a custom client.",
         call. = FALSE)
  }
  if (!requireNamespace("DBI", quietly = TRUE) ||
      !requireNamespace("jsonlite", quietly = TRUE)) {
    stop("pi_durable_transport() needs the 'DBI' and 'jsonlite' packages.", call. = FALSE)
  }
  con <- Rducknng::rducknng_connect()
  closed <- FALSE
  sequence <- 0L
  function(method, params = list()) {
    if (identical(method, "close")) {
      if (!closed) DBI::dbDisconnect(con, shutdown = TRUE)
      closed <<- TRUE
      return(invisible(NULL))
    }
    if (closed) stop("The durable transport is closed.", call. = FALSE)
    sequence <<- sequence + 1L
    params <- Filter(Negate(is.null), params)
    if (length(params) == 0L) params <- structure(list(), names = character(0))
    body <- jsonlite::toJSON(list(jsonrpc = "2.0", id = sequence,
                                 method = method, params = params),
                             auto_unbox = TRUE, null = "null")
    out <- DBI::dbGetQuery(con, paste0(
      "SELECT * FROM ducknng_request(?, encode(?), 300000, 0::UBIGINT)"
    ), params = list(url, as.character(body)))
    if (!isTRUE(out$ok[[1]])) stop(out$error[[1]], call. = FALSE)
    reply <- jsonlite::fromJSON(rawToChar(out$payload[[1]]), simplifyVector = FALSE)
    if (!is.null(reply$error)) stop(reply$error$message, call. = FALSE)
    reply$result
  }
}

#' Open a Pi agent client
#'
#' Unified entry point for both backends (`backend = "durable"` or `"cli"`).
#' Both expose `ask(prompt, schema = NULL, on_delta = NULL, ...)` and
#' `slash(command, args = NULL, ...)` with streaming (`on_delta`), structured
#' output (`schema`), and file attachments (`files`) as parameters.
#'
#' @param backend Either `"durable"` (default) or `"cli"` (`"rpc"` is accepted
#'   as an alias for `"cli"`).
#' @param ... For `backend = "durable"`: `url`, `transport`, `conversation_id`,
#'   `document`, `label`, `model`, `tools`, and defaults passed to `submit`.
#'   For `backend = "cli"`: defaults passed to [pi_run()] / [pi_stream()].
#' @return For `backend = "durable"`, a `pi_durable_agent` environment with:
#'   - `submit(prompt, schema = NULL, request_id = NULL, ...)`: non-blocking;
#'     returns a `pi_submission` handle.
#'   - `wait(handle = NULL, on_delta = NULL, timeout_ms = NULL)`: settles a
#'     submission, streaming live `LiveDoc` text deltas to `on_delta` and
#'     automatically executing any registered R `tools`.
#'   - `ask(prompt, schema = NULL, on_delta = NULL, request_id = NULL, ...)`:
#'     `wait(submit(...), on_delta = on_delta)`.
#'   - `stream(prompt, on_delta = NULL, ...)`: alias for
#'     `ask(prompt, on_delta = on_delta, ...)`.
#'   - `classify(state, schema, model = NULL, details = FALSE)`: stateless
#'     calibrated decision/classifier call reusing [pi_type_object()]
#'     (`pi_type_enum()`, `pi_type_boolean()`, `pi_type_number()`).
#'   - `fork(at_entry_id = NULL)`, `entries(limit = 100L, cursor = NULL)`,
#'     `usage()`, `abort(...)`, `signal(...)`, `steer(...)`, and `close()`.
#'
#'   For `backend = "cli"`, a `pi_cli_agent` (also `pi_rpc_agent`) list with
#'   `ask(prompt, schema = NULL, on_delta = NULL, ...)`, `stream(...)`, and
#'   `close()`.
#' @export
#' @examples
#' \dontrun{
#' host <- pi_durable_start(model = "openai-codex/gpt-5.6-sol")
#' agent <- host$agent(document = "report.Rmd")
#' agent$ask("Summarize the results", on_delta = cat)
#' agent$close()
#' host$stop()
#' }
pi_agent <- function(backend = c("durable", "cli", "rpc"), ...) {
  backend <- match.arg(backend)
  if (backend == "durable") return(.pi_durable_agent(...))
  defaults <- list(...)
  ask <- function(prompt, schema = NULL, on_delta = NULL, request_id = NULL, ...) {
    if (!is.null(schema)) .pi_schema_check(schema)
    send <- if (is.null(schema)) prompt else .pi_structured_prompt(prompt, schema)
    args <- utils::modifyList(defaults, c(list(prompt = send), list(...)))
    out <- if (!is.null(on_delta)) {
      do.call(pi_stream, utils::modifyList(args, list(on_delta = on_delta)))
    } else {
      do.call(pi_run, args)
    }
    if (is.null(schema)) out else pi_parse_structured(out, schema)
  }
  structure(list(
    ask = ask,
    stream = function(prompt, on_delta = function(text) cat(text), ...) {
      ask(prompt, on_delta = on_delta, ...)
    },
    slash = function(command, args = NULL, on_delta = NULL, ...) {
      msg <- .pi_format_slash(command, args)
      call_args <- utils::modifyList(defaults, c(list(prompt = msg, on_delta = on_delta), list(...)))
      do.call(pi_stream, call_args)
    },
    close = function() invisible(NULL)
  ), class = c("pi_cli_agent", "pi_rpc_agent"))
}

.pi_durable_string <- function(x, name) {
  if (!is.character(x) || length(x) != 1L || is.na(x) || !nzchar(x)) {
    stop("`", name, "` must be a non-empty string.", call. = FALSE)
  }
  invisible(x)
}

# Keep nested JSON values as list columns instead of flattening tool payloads.
.pi_durable_table <- function(x) {
  if (is.data.frame(x)) return(x)
  if (is.null(x) || length(x) == 0L) return(data.frame())
  if (!is.null(names(x))) x <- list(x)
  fields <- unique(unlist(lapply(x, names), use.names = FALSE))
  columns <- lapply(fields, function(name) {
    values <- lapply(x, function(row) row[[name]])
    scalar <- vapply(values, function(value) {
      is.atomic(value) && length(value) == 1L
    }, logical(1))
    if (all(scalar)) return(unlist(values, use.names = FALSE))
    I(values)
  })
  names(columns) <- fields
  as.data.frame(columns, optional = TRUE, stringsAsFactors = FALSE)
}

.pi_durable_agent <- function(url = getOption("piknit.durable.url"), transport = NULL,
                              conversation_id = NULL, document = "console",
                              label = "ask", model = NULL, tools = NULL,
                              commands = NULL, ...) {
  if (is.null(transport)) transport <- pi_durable_transport(url)
  if (!is.function(transport)) stop("`transport` must be a function.", call. = FALSE)
  .pi_durable_string(document, "document")
  .pi_durable_string(label, "label")
  if (!is.null(model)) .pi_durable_string(model, "model")
  tool_registry <- if (is.null(tools)) NULL else pi_tool_registry(tools)
  defaults <- list(...)
  agent <- new.env(parent = emptyenv())
  class(agent) <- "pi_durable_agent"
  agent$conversation_id <- conversation_id
  agent$model <- model
  agent$task_id <- NULL
  agent$submission_id <- NULL
  closed <- FALSE
  request <- function(method, params = list()) {
    if (closed) stop("The durable agent is closed.", call. = FALSE)
    transport(method, params)
  }
  agent$submit <- function(prompt, schema = NULL, request_id = NULL, ...) {
    .pi_durable_string(prompt, "prompt")
    if (!is.null(schema)) .pi_schema_check(schema)
    params <- utils::modifyList(defaults, list(...))
    turn_model <- params$model %||% model
    turn_label <- params$label %||% label
    params$label <- NULL
    request_id <- request_id %||% pi_durable_request_id(document, turn_label, prompt, turn_model)
    .pi_durable_string(request_id, "request_id")
    params$prompt <- if (is.null(schema)) prompt else .pi_structured_prompt(prompt, schema)
    params$requestId <- request_id
    params$conversationId <- agent$conversation_id
    params$model <- turn_model
    out <- request("submit", params)
    if (!is.null(out$conversationId)) agent$conversation_id <- out$conversationId
    agent$task_id <- out$taskId
    agent$submission_id <- out$submissionId
    if (is.null(agent$submission_id)) stop("submit did not return a submissionId.", call. = FALSE)
    structure(list(
      conversation_id = agent$conversation_id,
      submission_id = agent$submission_id,
      prompt = prompt,
      model = turn_model,
      schema = schema
    ), class = "pi_submission")
  }
  reply <- function(out, prompt, model) {
    if (isTRUE(out$status %in% c("failed", "aborted", "cancelled"))) {
      stop("Durable turn ", out$status, ": ", out$error %||% "no reply", call. = FALSE)
    }
    text <- out$reply %||% out$text
    if (!is.character(text)) stop("wait did not return reply text.", call. = FALSE)
    lines <- if (nzchar(text)) strsplit(text, "\n", fixed = TRUE)[[1L]] else ""
    new_pi_reply(lines, prompt = prompt, model = out$model %||% model)
  }
  wait_turn <- function(conversation_id = agent$conversation_id,
                        submission_id = agent$submission_id,
                        on_delta = NULL,
                        timeout_ms = NULL) {
    if (!is.null(on_delta) && !is.function(on_delta)) {
      stop("`on_delta` must be a function or NULL.", call. = FALSE)
    }
    seen <- ""
    repeat {
      params <- list(conversationId = conversation_id, submissionId = submission_id)
      if (!is.null(timeout_ms)) params$timeoutMs <- timeout_ms
      if (!is.null(on_delta)) {
        params$stream <- TRUE
        params$seenText <- seen
      }
      out <- request("wait", params)
      if (identical(out$status, "delta")) {
        delta <- out$delta %||% ""
        if (nzchar(delta)) on_delta(delta)
        seen <- out$seenText %||% paste0(seen, delta)
        next
      }
      if (identical(out$status, "tool_call")) {
        if (is.null(tool_registry)) {
          stop("Model invoked R tool '", out$job$name,
               "' but no `tools` were registered on this agent.", call. = FALSE)
        }
        res <- pi_tool_dispatch(tool_registry, out$job)
        pi_tool_reply(agent, out$job, res)
        seen <- ""
        next
      }
      if (!is.null(on_delta)) {
        final_text <- out$reply %||% out$text %||% ""
        if (is.character(final_text) && nzchar(final_text)) {
          tail_text <- if (nzchar(seen) && startsWith(final_text, seen)) {
            substr(final_text, nchar(seen) + 1L, nchar(final_text))
          } else if (!identical(final_text, seen)) {
            final_text
          } else {
            ""
          }
          if (nzchar(tail_text)) on_delta(tail_text)
        }
      }
      return(out)
    }
  }
  agent$wait <- function(handle = NULL, on_delta = NULL, timeout_ms = NULL) {
    cid <- if (is.list(handle)) handle$conversation_id %||% agent$conversation_id else agent$conversation_id
    sid <- if (is.list(handle)) handle$submission_id else handle %||% agent$submission_id
    prompt <- if (is.list(handle)) handle$prompt else NULL
    turn_model <- if (is.list(handle)) handle$model else model
    schema <- if (is.list(handle)) handle$schema else NULL
    out <- reply(wait_turn(cid, sid, on_delta = on_delta, timeout_ms = timeout_ms), prompt, turn_model)
    if (is.null(schema)) out else pi_parse_structured(out, schema)
  }
  agent$ask <- function(prompt, schema = NULL, on_delta = NULL, request_id = NULL, ...) {
    agent$wait(agent$submit(prompt, schema = schema, request_id = request_id, ...),
               on_delta = on_delta)
  }
  agent$stream <- function(prompt, on_delta = NULL, ...) {
    agent$ask(prompt, on_delta = on_delta, ...)
  }
  agent$slash <- function(command, args = NULL, on_delta = NULL, ...) {
    clean <- sub("^/+", "", trimws(command))
    if (!is.null(commands) && clean %in% names(commands)) {
      cmd <- commands[[clean]]
      arg_str <- if (is.null(args) || length(args) == 0L) "" else paste(as.character(args), collapse = " ")
      val <- if (length(formals(cmd$fn)) == 0L) cmd$fn() else cmd$fn(arg_str)
      text <- .pi_extension_format_value(val)
      if (!is.null(on_delta) && nzchar(text)) on_delta(text)
      return(new_pi_reply(if (nzchar(text)) strsplit(text, "\n", fixed = TRUE)[[1L]] else character(0),
                          prompt = .pi_format_slash(command, args), model = model))
    }
    agent$ask(.pi_format_slash(command, args), on_delta = on_delta, ...)
  }
  agent$classify <- function(state, schema, model = NULL, details = FALSE) {
    if (is.character(state) && length(state) == 1L) state <- list(text = state)
    if (!is.list(state) || is.null(names(state)) || any(!nzchar(names(state)))) {
      stop("`state` must be a named list or a single character string.", call. = FALSE)
    }
    questions <- .pi_schema_to_questions(schema)
    params <- list(state = state, questions = questions, model = model %||% agent$model)
    out <- request("classify", params)
    .pi_format_classification(out, details = details)
  }
  agent$signal <- function(name, payload = list(), task_id = NULL, key = NULL) {
    .pi_durable_string(name, "name")
    if (!is.list(payload)) stop("`payload` must be a list.", call. = FALSE)
    params <- list(conversationId = agent$conversation_id,
                   taskId = task_id %||% agent$task_id, name = name, payload = payload)
    if (!is.null(key)) params$key <- key
    request("signal", params)
  }
  agent$steer <- function(prompt, ...) {
    .pi_durable_string(prompt, "prompt")
    agent$signal("steer", c(list(prompt = prompt), list(...)))
  }
  agent$abort <- function(...) {
    request("abort", utils::modifyList(list(conversationId = agent$conversation_id,
                                           taskId = agent$task_id), list(...)))
  }
  agent$fork <- function(at_entry_id = NULL) {
    out <- request("fork", list(conversationId = agent$conversation_id, atEntryId = at_entry_id))
    if (is.null(out$conversationId)) stop("fork did not return a conversationId.", call. = FALSE)
    agent$conversation_id <- out$conversationId
    agent$task_id <- NULL
    agent$submission_id <- NULL
    agent
  }
  agent$entries <- function(limit = 100L, cursor = NULL) {
    if (!is.numeric(limit) || length(limit) != 1L || !is.finite(limit) ||
        limit < 1 || limit != floor(limit)) {
      stop("`limit` must be a positive whole number.", call. = FALSE)
    }
    out <- request("entries", list(conversationId = agent$conversation_id,
                                   limit = limit, cursor = cursor))
    rows <- .pi_durable_table(if (is.data.frame(out)) out else out$items %||% out)
    attr(rows, "cursor") <- out[["next"]]
    rows
  }
  agent$usage <- function() {
    out <- request("usage", list(conversationId = agent$conversation_id))
    .pi_durable_table(if (is.data.frame(out)) out else out$usage %||% out)
  }
  agent$close <- function() {
    if (!closed) request("close", list())
    closed <<- TRUE
    invisible(NULL)
  }
  agent
}
