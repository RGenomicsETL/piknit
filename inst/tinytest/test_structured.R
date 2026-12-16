# Schemas retain JSON types, descriptions, and composable property lists.
string <- pi_type_string("A name")
number <- pi_type_number()
integer <- pi_type_integer()
boolean <- pi_type_boolean()
enum <- pi_type_enum(c("yes", "no"), "Decision")
array <- pi_type_array(string, "Names")
object <- pi_type_object(name = string, score = number, .description = "Record")
for (schema in list(string, number, integer, boolean, enum, array, object)) {
  expect_true(inherits(schema, "pi_schema"))
  expect_true(is.list(schema))
}
expect_identical(string$type, "string")
expect_identical(string$description, "A name")
expect_identical(number$type, "number")
expect_identical(integer$type, "integer")
expect_identical(boolean$type, "boolean")
expect_identical(enum$enum, list("yes", "no"))
expect_identical(enum$description, "Decision")
expect_identical(array$items, unclass(string))
expect_identical(array$description, "Names")
expect_identical(object$properties$name, unclass(string))
expect_identical(object$required, list("name", "score"))
expect_identical(object$additionalProperties, FALSE)
expect_identical(object$description, "Record")
expect_identical(pi_type_object(x = string, .required = character())$required, list())
expect_identical(pi_type_object(x = string, .additional_properties = TRUE)$additionalProperties, TRUE)
expect_error(pi_type_string(1), pattern = "description")
expect_error(pi_type_enum(character()), pattern = "values")
expect_error(pi_type_enum(c(1, Inf)), pattern = "values")
expect_error(pi_type_enum(NA), pattern = "values")
expect_error(pi_type_array("string"), pattern = "schema")
expect_error(pi_type_object(string), pattern = "names")
expect_error(pi_type_object(x = string, x = number), pattern = "names")
expect_error(pi_type_object(x = string, .required = "other"), pattern = "required")
expect_error(pi_type_object(.additional_properties = NA), pattern = "additional_properties")

if (requireNamespace("jsonlite", quietly = TRUE)) {
  # JSON serialization preserves arrays even for singleton enums and keys.
  for (schema in list(string, number, integer, boolean, enum, array, object,
                      pi_type_object(), pi_type_enum("only"))) {
    json <- jsonlite::toJSON(unclass(schema), auto_unbox = TRUE)
    expect_true(jsonlite::validate(json))
    decoded <- jsonlite::fromJSON(json, simplifyVector = FALSE)
    expect_identical(decoded$type, schema$type)
  }
  singleton <- pi_type_object(x = pi_type_enum("only"))
  decoded <- jsonlite::fromJSON(jsonlite::toJSON(unclass(singleton), auto_unbox = TRUE),
                                simplifyVector = FALSE)
  expect_identical(decoded$required, list("x"))
  expect_identical(decoded$properties$x$enum, list("only"))
  expect_identical(jsonlite::fromJSON(jsonlite::toJSON(unclass(pi_type_object()),
                   auto_unbox = TRUE), simplifyVector = FALSE)$properties,
                   structure(list(), names = character()))

  # Parsing validates before converting nested records and homogeneous arrays.
  expect_identical(pi_parse_structured('"Ada"', string), "Ada")
  expect_equal(pi_parse_structured("2.5", number), 2.5)
  expect_equal(pi_parse_structured("2", integer), 2)
  expect_identical(pi_parse_structured("true", boolean), TRUE)
  expect_identical(pi_parse_structured('"yes"', enum), "yes")
  expect_equal(pi_parse_structured("2", pi_type_enum(c(1, 2))), 2)
  expect_identical(pi_parse_structured("false", pi_type_enum(c(TRUE, FALSE))), FALSE)
  expect_identical(pi_parse_structured('["a", "b"]', array), c("a", "b"))
  expect_identical(pi_parse_structured("[]", array), character())
  expect_identical(pi_parse_structured("[]", pi_type_array(integer)), integer())
  expect_identical(pi_parse_structured("[]", pi_type_array(boolean)), logical())
  expect_equal(pi_parse_structured("[1, 2.5]", pi_type_array(number)), c(1, 2.5))
  expect_identical(pi_parse_structured("{}", pi_type_object()),
                   structure(list(), names = character()))
  expect_equal(pi_parse_structured('{"name":"Ada","score":2}', object),
               list(name = "Ada", score = 2))
  fenced <- c("Here is the result:", "```json", '{"name":"Ada","score":2}', "```", "Done.")
  expect_equal(pi_parse_structured(fenced, object), list(name = "Ada", score = 2))
  expect_identical(pi_parse_structured('```\n"Ada"\n```', string), "Ada")
  nested <- pi_type_object(rows = pi_type_array(object), flags = pi_type_array(boolean))
  expect_equal(pi_parse_structured('{"rows":[{"name":"Ada","score":2}],"flags":[true,false]}', nested),
               list(rows = list(list(name = "Ada", score = 2)), flags = c(TRUE, FALSE)))
  optional <- pi_type_object(name = string, score = number, .required = "name")
  expect_identical(pi_parse_structured('{"name":"Ada"}', optional), list(name = "Ada"))
  open <- pi_type_object(name = string, .additional_properties = TRUE)
  expect_identical(pi_parse_structured('{"name":"Ada","extra":null}', open),
                   list(name = "Ada", extra = NULL))
  expect_error(pi_parse_structured('{"name":"Ada"}', object), pattern = "missing required key: score")
  expect_error(pi_parse_structured('{"name":2,"score":1}', object), pattern = "expected string")
  expect_error(pi_parse_structured('"maybe"', enum), pattern = "enum")
  expect_error(pi_parse_structured("null", string), pattern = "expected string")
  expect_error(pi_parse_structured("1.5", integer), pattern = "expected integer")
  expect_error(pi_parse_structured("1", boolean), pattern = "expected boolean")
  expect_error(pi_parse_structured("{}", array), pattern = "expected array")
  expect_error(pi_parse_structured("[]", object), pattern = "expected object")
  expect_error(pi_parse_structured('["a",2]', array), pattern = "expected string")
  expect_error(pi_parse_structured('{"name":"Ada","score":1,"extra":2}', object), pattern = "unexpected key")
  expect_error(pi_parse_structured("not JSON", object))
  expect_error(pi_parse_structured(NA_character_, object), pattern = "text")

  # The host mock caches completed submissions by requestId across clients.
  calls <- list()
  cache <- new.env(parent = emptyenv())
  executions <- 0L
  interrupt <- FALSE
  mock <- function(method, params) {
    calls[[length(calls) + 1L]] <<- list(method = method, params = params)
    switch(method,
      submit = {
        id <- params$requestId
        if (!exists(id, envir = cache, inherits = FALSE)) {
          if (interrupt) stop("interrupted")
          executions <<- executions + 1L
          assign(id, list(status = "completed", text = '{"name":"Ada","score":2}'),
                 envir = cache)
        }
        list(conversationId = "batch-conversation", submissionId = id)
      },
      wait = get(params$submissionId, envir = cache, inherits = FALSE),
      close = NULL,
      stop("Unexpected method: ", method)
    )
  }
  agent <- pi_agent(backend = "durable", transport = mock, model = "test-model")
  result <- pi_ask_structured(agent, "Give a record", object, request_id = "structured-id", temperature = 0)
  expect_equal(result, list(name = "Ada", score = 2))
  expect_identical(calls[[1]]$params$requestId, "structured-id")
  expect_identical(calls[[1]]$params$temperature, 0)
  expect_true(grepl("Give a record\n\nReturn only JSON", calls[[1]]$params$prompt, fixed = TRUE))
  schema_text <- sub("^[\\s\\S]*JSON Schema:\n", "", calls[[1]]$params$prompt, perl = TRUE)
  expect_identical(jsonlite::fromJSON(schema_text, simplifyVector = FALSE), unclass(object))

  # Recreating the client resumes completed items without executing them again.
  prompts <- c("First record", "Second record")
  before <- executions
  rows <- pi_map(agent, prompts, object, document = "report", label_prefix = "row")
  expect_identical(rows, data.frame(name = c("Ada", "Ada"), score = c(2, 2)))
  expect_identical(executions, before + 2L)
  submissions <- Filter(function(call) call$method == "submit", calls)
  ids <- vapply(tail(submissions, 2), function(call) call$params$requestId, character(1))
  expected <- vapply(seq_along(prompts), function(i) {
    pi_durable_request_id("report", paste0("row-", i), prompts[[i]], "test-model")
  }, character(1))
  expect_identical(ids, expected)
  resumed <- pi_agent(backend = "durable", transport = mock, model = "test-model")
  expect_identical(pi_map(resumed, prompts, object, document = "report", label_prefix = "row"), rows)
  expect_identical(executions, before + 2L)

  # A partially completed batch replays its first item before continuing.
  interrupt <- TRUE
  expect_error(pi_map(resumed, c(prompts, "Third record"), object,
                      document = "report", label_prefix = "row"), pattern = "interrupted")
  expect_identical(executions, before + 2L)
  interrupt <- FALSE
  expect_equal(nrow(pi_map(resumed, c(prompts, "Third record"), object,
                           document = "report", label_prefix = "row")), 3L)
  expect_identical(executions, before + 3L)
  invisible(pi_map(agent, prompts[1], object, document = "report", label_prefix = "row", model = "override"))
  expect_identical(tail(Filter(function(call) call$method == "submit", calls), 1)[[1]]$params$requestId,
                   pi_durable_request_id("report", "row-1", prompts[[1]], "override"))
  plain <- pi_map(agent, prompts, document = "plain")
  expect_true(all(vapply(plain, inherits, logical(1), "pi_reply")))
  expect_identical(pi_map(agent, character()), list())
  expect_identical(pi_map(agent, character(), object), data.frame(name = character(), score = numeric()))
  expect_error(pi_map(agent, NA_character_), pattern = "prompts")
  expect_error(pi_map(agent, prompts, request_id = "fixed"), pattern = "request_id")

  # Optional scalars use typed missing values; nested results stay as lists.
  optional_agent <- pi_agent(transport = function(method, params) {
    if (method == "submit") return(list(submissionId = "optional"))
    list(text = '{"name":"Ada"}')
  })
  expect_identical(pi_map(optional_agent, "one", optional),
                   data.frame(name = "Ada", score = NA_real_))
  nested_agent <- pi_agent(transport = function(method, params) {
    if (method == "submit") return(list(submissionId = "nested"))
    list(text = '{"names":["Ada"]}')
  })
  expect_identical(pi_map(nested_agent, "one", pi_type_object(names = array)),
                   list(list(names = "Ada")))
  scalar_agent <- pi_agent(transport = function(method, params) {
    if (method == "submit") return(list(submissionId = "scalar"))
    list(text = '"Ada"')
  })
  expect_identical(pi_map(scalar_agent, c("one", "two"), string), list("Ada", "Ada"))
  expect_error(pi_ask_structured(scalar_agent, "one", object), pattern = "expected object")
}

# Non-blocking submit/wait and concurrent pi_map submit all prompts before waiting.
order_log <- character()
seq_id <- 0L
async_agent <- pi_agent(transport = function(method, params) {
  order_log <<- c(order_log, method)
  if (method == "submit") {
    seq_id <<- seq_id + 1L
    return(list(conversationId = 1L, submissionId = seq_id))
  }
  if (method == "wait") {
    return(list(status = "done", reply = paste0("reply-", params$submissionId)))
  }
  NULL
})
h1 <- async_agent$submit("first")
h2 <- async_agent$submit("second")
expect_inherits(h1, "pi_submission")
expect_identical(as.character(async_agent$wait(h2)), "reply-2")
expect_identical(as.character(async_agent$wait(h1)), "reply-1")
expect_identical(order_log, c("submit", "submit", "wait", "wait"))

order_log <- character()
res_concurrent <- pi_map(async_agent, c("a", "b", "c"), concurrent = TRUE)
expect_identical(order_log, c("submit", "submit", "submit", "wait", "wait", "wait"))
expect_equal(length(res_concurrent), 3L)
async_agent$close()

# Decision / classifier models via agent$classify() reusing pi_type_*()
cls_schema <- pi_type_object(
  relevant = pi_type_boolean("Is this about scRNA-seq?"),
  topic = pi_type_enum(c("genomics", "imaging", "clinical"), "Primary topic"),
  quality = pi_type_number("Abstract quality")
)
qs <- piknit:::.pi_schema_to_questions(cls_schema)
expect_identical(qs$relevant$type, "bool")
expect_identical(qs$topic$type, "choice")
expect_identical(names(qs$topic$criteria), c("genomics", "imaging", "clinical"))
expect_identical(qs$quality$type, "score")

expect_error(
  piknit:::.pi_schema_to_questions(pi_type_object(free = pi_type_string("Free text"))),
  pattern = "decision models support"
)

got_cls_params <- NULL
cls_agent <- pi_agent("durable", transport = function(method, params = list()) {
  if (method == "classify") {
    got_cls_params <<- params
    return(list(
      api = "pi-decision",
      provider = "mock",
      model = "dec-1",
      stopReason = "stop",
      answers = list(
        relevant = list(type = "bool", probability = 0.92),
        topic = list(type = "choice", choice = "genomics",
                     probabilities = list(genomics = 0.9, imaging = 0.05, clinical = 0.05),
                     confidence = 0.9),
        quality = list(type = "score", score = 0.85, confidence = 0.8)
      )
    ))
  }
  NULL
})

res_cls <- cls_agent$classify(list(title = "scRNA-seq QC"), schema = cls_schema, model = "mock/dec-1")
expect_identical(got_cls_params$model, "mock/dec-1")
expect_identical(got_cls_params$state$title, "scRNA-seq QC")
expect_true(isTRUE(res_cls$relevant))
expect_identical(res_cls$topic, "genomics")
expect_equal(res_cls$quality, 0.85)
expect_equal(attr(res_cls, "pi_classify")$answers$relevant$probability, 0.92)

res_df <- cls_agent$classify("Single-cell RNA-seq abstract", schema = cls_schema,
                             model = "mock/dec-1", details = TRUE)
expect_true(is.data.frame(res_df))
expect_identical(res_df$question, c("relevant", "topic", "quality"))
expect_identical(res_df$value, c("TRUE", "genomics", "0.85"))
expect_equal(res_df$probability[1], 0.92)
expect_equal(res_df$confidence[2], 0.9)
cls_agent$close()
