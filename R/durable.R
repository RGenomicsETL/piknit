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
#' The durable backend submits idempotent turns to a persistent host. Supply a
#' transport function to use a custom client without Rducknng. Request fields
#' use the host's camel-case names (`conversationId`, `taskId`, `requestId`).
#'
#' @param backend Either "durable" or "rpc". The RPC backend uses [pi_stream()].
#' @param ... For the durable backend: `url`, `transport`, `conversation_id`,
#'   `document`, `label`, `model`, and defaults passed to `submit`. For RPC:
#'   defaults passed to [pi_stream()]. Per-turn arguments override defaults.
#' @return For the durable backend, a `pi_durable_agent` environment with
#'   `submit(prompt, request_id = NULL, ...)` (non-blocking, returns a
#'   `pi_submission` handle), `wait(handle = NULL, timeout_ms = NULL)` (settles
#'   a submission and pumps any registered R `tools`), `ask(prompt,
#'   request_id = NULL, ...)` (`wait(submit(...))`), `stream(prompt,
#'   on_delta = NULL, ...)`, `steer(prompt, ...)`, `abort(...)`,
#'   `fork(at_entry_id = NULL)`, `entries(limit = 100L, cursor = NULL)`,
#'   `usage()`, `signal(name, payload = list(), task_id = NULL, key = NULL)`,
#'   and `close()` methods. `ask()`, `wait()`, and `stream()` return a
#'   [pi_reply]. `fork()` updates `conversation_id` and returns the same client.
#'   `entries()` and `usage()` return data frames; the entries frame carries its
#'   pagination `cursor` as an attribute. `stream()` delivers persisted assistant
#'   text through `on_delta`; live incremental streaming is available in the
#'   Node host (`streamDurableTurn()`). Closing a client releases its transport,
#'   not the durable conversation.
#' @export
#' @examples
#' \dontrun{
#' agent <- pi_agent(url = "ipc:///tmp/piknit.ipc", document = "report.Rmd")
#' agent$ask("Summarize the results", label = "summary")
#' agent$close()
#' }
pi_agent <- function(backend = c("durable", "rpc"), ...) {
  backend <- match.arg(backend)
  if (backend == "durable") return(.pi_durable_agent(...))
  defaults <- list(...)
  stream <- function(prompt, ...) {
    do.call(pi_stream, utils::modifyList(defaults, c(list(prompt = prompt), list(...))))
  }
  structure(list(ask = function(prompt, request_id = NULL, ...) stream(prompt, on_delta = NULL, ...),
                 stream = stream, close = function() invisible(NULL)),
            class = "pi_rpc_agent")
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
                              label = "ask", model = NULL, tools = NULL, ...) {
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
  agent$submit <- function(prompt, request_id = NULL, ...) {
    .pi_durable_string(prompt, "prompt")
    params <- utils::modifyList(defaults, list(...))
    turn_model <- params$model %||% model
    turn_label <- params$label %||% label
    params$label <- NULL
    request_id <- request_id %||% pi_durable_request_id(document, turn_label, prompt, turn_model)
    .pi_durable_string(request_id, "request_id")
    params$prompt <- prompt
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
      model = turn_model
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
                        timeout_ms = NULL) {
    repeat {
      params <- list(conversationId = conversation_id, submissionId = submission_id)
      if (!is.null(timeout_ms)) params$timeoutMs <- timeout_ms
      out <- request("wait", params)
      if (!identical(out$status, "tool_call")) return(out)
      if (is.null(tool_registry)) {
        stop("Model invoked R tool '", out$job$name,
             "' but no `tools` were registered on this agent.", call. = FALSE)
      }
      res <- pi_tool_dispatch(tool_registry, out$job)
      pi_tool_reply(agent, out$job, res)
    }
  }
  agent$wait <- function(handle = NULL, timeout_ms = NULL) {
    cid <- if (is.list(handle)) handle$conversation_id %||% agent$conversation_id else agent$conversation_id
    sid <- if (is.list(handle)) handle$submission_id else handle %||% agent$submission_id
    prompt <- if (is.list(handle)) handle$prompt else NULL
    turn_model <- if (is.list(handle)) handle$model else model
    reply(wait_turn(cid, sid, timeout_ms = timeout_ms), prompt, turn_model)
  }
  agent$ask <- function(prompt, request_id = NULL, ...) {
    agent$wait(agent$submit(prompt, request_id = request_id, ...))
  }
  agent$stream <- function(prompt, on_delta = NULL, ...) {
    if (is.null(on_delta)) return(agent$ask(prompt, ...))
    if (!is.function(on_delta)) {
      stop("`on_delta` must be a function or NULL.", call. = FALSE)
    }
    # Establish a boundary so callbacks contain only this submission's text.
    prior <- request("events", list(conversationId = agent$conversation_id, sinceSeq = 0L))
    since <- if (length(prior) > 0L) max(vapply(prior, function(event) event$seq, numeric(1))) else 0L
    handle <- agent$submit(prompt, ...)
    out <- wait_turn(handle$conversation_id, handle$submission_id)
    events <- request("events", list(conversationId = handle$conversation_id, sinceSeq = since))
    for (event in events) {
      for (message in event$entry$model) {
        if (!identical(message$role, "assistant")) next
        for (block in message$content) {
          if (identical(block$type, "text")) on_delta(block$text)
        }
      }
    }
    reply(out, prompt, handle$model)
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
