#' Describe structured Pi output
#'
#' Builds plain JSON Schema lists with class `pi_schema`. Object properties are
#' named arguments; all properties are required unless `.required` selects a
#' subset. Extra object properties are rejected by default.
#'
#' @param description,.description Optional description (a single string).
#' @param values Non-empty character, numeric, or logical vector of enum values.
#' @param items Schema for each array element.
#' @param ... Named property schemas.
#' @param .required Character vector of required property names, or `NULL` for
#'   all properties. Use `character()` to make every property optional.
#' @param .additional_properties Whether to allow unspecified properties.
#' @return A `pi_schema` list.
#' @name pi_schema
NULL

.pi_schema <- function(type, description = NULL, ...) {
  if (!is.null(description)) .pi_durable_string(description, "description")
  out <- c(list(type = type), list(...))
  if (!is.null(description)) out$description <- description
  structure(out, class = "pi_schema")
}

#' @rdname pi_schema
#' @export
pi_type_string <- function(description = NULL) {
  .pi_schema("string", description)
}

#' @rdname pi_schema
#' @export
pi_type_number <- function(description = NULL) {
  .pi_schema("number", description)
}

#' @rdname pi_schema
#' @export
pi_type_integer <- function(description = NULL) {
  .pi_schema("integer", description)
}

#' @rdname pi_schema
#' @export
pi_type_boolean <- function(description = NULL) {
  .pi_schema("boolean", description)
}

#' @rdname pi_schema
#' @export
pi_type_enum <- function(values, description = NULL) {
  if (!(is.character(values) || is.numeric(values) || is.logical(values)) ||
      length(values) == 0L || anyNA(values) ||
      (is.numeric(values) && any(!is.finite(values)))) {
    stop("`values` must be a non-empty vector of JSON scalars.", call. = FALSE)
  }
  type <- if (is.character(values)) "string" else if (is.logical(values)) "boolean" else "number"
  .pi_schema(type, description, enum = unname(as.list(unique(values))))
}

#' @rdname pi_schema
#' @export
pi_type_array <- function(items, description = NULL) {
  .pi_schema_check(items)
  .pi_schema("array", description, items = unclass(items))
}

#' @rdname pi_schema
#' @export
pi_type_object <- function(..., .description = NULL, .required = NULL,
                           .additional_properties = FALSE) {
  properties <- list(...)
  fields <- names(properties)
  if (length(properties) && (is.null(fields) || any(!nzchar(fields)) || anyDuplicated(fields))) {
    stop("Object properties must have unique, non-empty names.", call. = FALSE)
  }
  lapply(properties, .pi_schema_check)
  required <- .required %||% fields
  if (!is.null(required) && (!is.character(required) || anyNA(required) ||
                            anyDuplicated(required) || any(!required %in% fields))) {
    stop("`.required` must name object properties.", call. = FALSE)
  }
  if (!is.logical(.additional_properties) || length(.additional_properties) != 1L ||
      is.na(.additional_properties)) {
    stop("`.additional_properties` must be TRUE or FALSE.", call. = FALSE)
  }
  if (length(properties) == 0L) properties <- structure(list(), names = character())
  .pi_schema("object", .description, properties = lapply(properties, unclass),
             required = unname(as.list(required)), additionalProperties = .additional_properties)
}

.pi_schema_check <- function(schema) {
  if (!is.list(schema) || !is.character(schema$type) || length(schema$type) != 1L ||
      !schema$type %in% c("string", "number", "integer", "boolean", "array", "object")) {
    stop("`schema` must be a supported JSON Schema list.", call. = FALSE)
  }
  invisible(NULL)
}

#' Parse and validate structured Pi output
#'
#' Accepts raw JSON or a fenced JSON block, including a block surrounded by
#' prose. Validates types, required properties, extra properties, enums, and
#' array elements. JSON null does not satisfy the supported schema types.
#'
#' @param text Reply text, as character lines or a [pi_reply].
#' @param schema A schema built with [pi_type_object()] or another type builder.
#' @return A named list for an object, an atomic vector for a homogeneous scalar
#'   array, a list for other arrays, or a scalar value.
#' @export
pi_parse_structured <- function(text, schema) {
  .pi_schema_check(schema)
  if (!requireNamespace("jsonlite", quietly = TRUE)) {
    stop("pi_parse_structured() needs the 'jsonlite' package.", call. = FALSE)
  }
  if (!is.character(text) || !length(text) || anyNA(text)) {
    stop("`text` must contain JSON text.", call. = FALSE)
  }
  text <- trimws(paste(as.character(text), collapse = "\n"))
  fence <- regexec("```(?:json)?[[:space:]]*\n?([\\s\\S]*?)```", text,
                   perl = TRUE, ignore.case = TRUE)
  block <- regmatches(text, fence)[[1L]]
  if (length(block) > 0L) text <- block[[2L]]
  value <- jsonlite::fromJSON(text, simplifyVector = FALSE)
  .pi_structured_value(value, schema, "$")
}

.pi_structured_value <- function(value, schema, path) {
  .pi_schema_check(schema)
  scalar <- is.atomic(value) && length(value) == 1L && !anyNA(value)
  valid <- switch(schema$type,
    string = scalar && is.character(value),
    number = scalar && is.numeric(value) && is.finite(value),
    integer = scalar && is.numeric(value) && is.finite(value) && value == floor(value),
    boolean = scalar && is.logical(value),
    object = is.list(value) && !is.null(names(value)),
    array = is.list(value) && is.null(names(value)))
  if (!valid) stop(path, ": expected ", schema$type, ".", call. = FALSE)
  if (!is.null(schema$enum) && !any(vapply(as.list(schema$enum), function(option) {
    identical(value, option) || (is.numeric(value) && is.numeric(option) && value == option)
  }, logical(1)))) {
    stop(path, ": value is not in enum.", call. = FALSE)
  }
  if (schema$type == "object") {
    missing <- setdiff(unlist(schema$required, use.names = FALSE), names(value))
    if (length(missing) > 0L) {
      stop(path, ": missing required key: ", paste(missing, collapse = ", "), call. = FALSE)
    }
    extra <- setdiff(names(value), names(schema$properties))
    if (identical(schema$additionalProperties, FALSE) && length(extra)) {
      stop(path, ": unexpected key: ", paste(extra, collapse = ", "), call. = FALSE)
    }
    for (name in intersect(names(value), names(schema$properties))) {
      value[name] <- list(.pi_structured_value(value[[name]], schema$properties[[name]],
                                              paste0(path, ".", name)))
    }
  }
  if (schema$type == "array") {
    value <- lapply(seq_along(value), function(i) {
      .pi_structured_value(value[[i]], schema$items, paste0(path, "[", i, "]"))
    })
    if (schema$items$type %in% c("string", "number", "integer", "boolean")) {
      if (length(value) > 0L) return(unlist(value, use.names = FALSE))
      return(switch(schema$items$type, string = character(), boolean = logical(),
                    integer = integer(), number = numeric()))
    }
  }
  value
}

#' Ask a Pi agent for structured output
#'
#' Adds JSON Schema instructions to the prompt, then parses and validates the
#' reply. Validation errors are reported without an automatic retry.
#'
#' @param agent A Pi agent with an `ask()` method.
#' @param prompt The user prompt (a single string).
#' @param schema A schema built with the `pi_type_*()` functions.
#' @param request_id Optional durable request id.
#' @param ... Additional arguments passed to `agent$ask()`.
#' @return The result of [pi_parse_structured()].
#' @export
pi_ask_structured <- function(agent, prompt, schema, request_id = NULL, ...) {
  .pi_durable_string(prompt, "prompt")
  .pi_schema_check(schema)
  if (!requireNamespace("jsonlite", quietly = TRUE)) {
    stop("pi_ask_structured() needs the 'jsonlite' package.", call. = FALSE)
  }
  instructions <- jsonlite::toJSON(unclass(schema), auto_unbox = TRUE)
  prompt <- paste0(prompt, "\n\nReturn only JSON matching this JSON Schema:\n", instructions)
  reply <- agent$ask(prompt, request_id = request_id, ...)
  pi_parse_structured(reply, schema)
}

#' Ask a Pi agent for a batch of replies
#'
#' Each item uses a durable request id derived from the document, item label,
#' original prompt, and model. The durable host replays completed requests on
#' resubmission; this function keeps no local cache. Keep the schema and agent
#' settings fixed when resuming a batch, or use a different document or prefix.
#'
#' @param agent A Pi agent with an `ask()` method.
#' @param prompts Character vector of prompts.
#' @param schema Optional structured output schema.
#' @param document Document identifier for durable request ids.
#' @param label_prefix Prefix for item labels, followed by `-` and the item index.
#' @param concurrent When `TRUE` (default) and `agent` supports non-blocking
#'   `submit()`/`wait()`, submit all prompts upfront before waiting for results.
#' @param ... Arguments passed to `agent$submit()` / `agent$ask()`, including an
#'   optional `model`.
#' @return A list of [pi_reply] objects or structured results. Object schemas
#'   with scalar properties produce a data frame, with `NA` for absent optional
#'   properties. Results with unspecified extra properties remain a list.
#' @export
pi_map <- function(agent, prompts, schema = NULL, document = "batch",
                   label_prefix = "item", concurrent = TRUE, ...) {
  if (!is.character(prompts) || anyNA(prompts) || any(!nzchar(prompts))) {
    stop("`prompts` must be a character vector of non-empty strings.", call. = FALSE)
  }
  .pi_durable_string(document, "document")
  .pi_durable_string(label_prefix, "label_prefix")
  if (!is.null(schema)) .pi_schema_check(schema)
  dots <- list(...)
  if ("request_id" %in% names(dots)) {
    stop("pi_map() assigns per-item request ids; omit `request_id`.", call. = FALSE)
  }
  model <- dots$model
  if (is.null(model) && inherits(agent, "pi_durable_agent")) {
    model <- environment(agent$ask)$model
  }
  use_async <- isTRUE(concurrent) && is.function(agent$submit) && is.function(agent$wait)
  if (use_async) {
    instructions <- if (!is.null(schema)) {
      if (!requireNamespace("jsonlite", quietly = TRUE)) {
        stop("pi_map() with `schema` needs the 'jsonlite' package.", call. = FALSE)
      }
      jsonlite::toJSON(unclass(schema), auto_unbox = TRUE)
    }
    handles <- lapply(seq_along(prompts), function(i) {
      raw_prompt <- prompts[[i]]
      id <- pi_durable_request_id(document, paste0(label_prefix, "-", i), raw_prompt, model)
      send <- if (is.null(schema)) raw_prompt else {
        paste0(raw_prompt, "\n\nReturn only JSON matching this JSON Schema:\n", instructions)
      }
      agent$submit(send, request_id = id, ...)
    })
    results <- lapply(handles, function(h) {
      out <- agent$wait(h)
      if (is.null(schema)) out else pi_parse_structured(out, schema)
    })
  } else {
    results <- lapply(seq_along(prompts), function(i) {
      prompt <- prompts[[i]]
      id <- pi_durable_request_id(document, paste0(label_prefix, "-", i), prompt, model)
      if (is.null(schema)) return(agent$ask(prompt, request_id = id, ...))
      pi_ask_structured(agent, prompt, schema, request_id = id, ...)
    })
  }
  if (is.null(schema) || schema$type != "object") return(results)
  scalar <- vapply(schema$properties, function(property) {
    property$type %in% c("string", "number", "integer", "boolean")
  }, logical(1))
  fields <- names(schema$properties)
  if (!all(scalar) || any(vapply(results, function(row) {
    any(!names(row) %in% fields)
  }, logical(1)))) return(results)
  columns <- lapply(schema$properties, function(property) {
    switch(property$type, string = NA_character_, boolean = NA,
           integer = NA_real_, number = NA_real_)
  })
  for (name in fields) {
    columns[[name]] <- vapply(results, function(row) row[[name]] %||% columns[[name]],
                              columns[[name]])
  }
  if (length(columns) == 0L) return(data.frame(row.names = seq_along(results)))
  as.data.frame(columns, optional = TRUE, stringsAsFactors = FALSE)
}
