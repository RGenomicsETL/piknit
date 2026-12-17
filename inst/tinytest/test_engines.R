# engines register with knitr
register_engines()
engines <- knitr::knit_engines$get()
expect_true("pi" %in% names(engines))
expect_true("pish" %in% names(engines))
expect_true(is.function(engines$pi))
expect_true(is.function(engines$pish))

# The rendered pi command shows the same execution options and one wrapped prompt.
old_bin <- Sys.getenv("PIKNIT_PI", unset = NA_character_)
old_bin_option <- getOption("piknit.bin")
on.exit(if (is.na(old_bin)) Sys.unsetenv("PIKNIT_PI") else Sys.setenv(PIKNIT_PI = old_bin), add = TRUE)
on.exit(options(piknit.bin = old_bin_option), add = TRUE)
Sys.setenv(PIKNIT_PI = "pi-does-not-exist-xyz")
options(piknit.bin = "pi-does-not-exist-xyz")
pi_eng <- knitr::knit_engines$get("pi")
rendered <- as.character(pi_eng(list(
  code = "count the variants by consequence in the declared manifest without using shell tools",
  provider = "openai-codex",
  model = "gpt-5.4",
  thinking = "medium",
  extension = "./extension/index.ts",
  no_extensions = TRUE,
  session = NULL,
  timeout = 5,
  dir = NULL
)))
expect_true(grepl(paste("--provider", shQuote("openai-codex")), rendered, fixed = TRUE))
expect_true(grepl(paste("--model", shQuote("gpt-5.4")), rendered, fixed = TRUE))
expect_true(grepl(paste("--thinking", shQuote("medium")), rendered, fixed = TRUE))
expect_true(grepl(paste("-e", shQuote("./extension/index.ts")), rendered, fixed = TRUE))
expect_true(grepl("--no-extensions", rendered, fixed = TRUE))
expect_true(grepl("--no-session -p", rendered, fixed = TRUE))
expect_true(grepl("$(printf %s", rendered, fixed = TRUE))

# A nonzero Pi process fails the document render.
false_bin <- unname(Sys.which("false"))
if (.Platform$OS.type == "unix" && nzchar(false_bin)) {
  Sys.setenv(PIKNIT_PI = false_bin)
  options(piknit.bin = false_bin)
  expect_error(suppressWarnings(pi_eng(list(
    code = "run one turn",
    provider = "openai-codex",
    model = "gpt-5.4",
    thinking = NULL,
    extension = NULL,
    no_extensions = FALSE,
    session = NULL,
    timeout = 5,
    dir = NULL
  ))), pattern = "pi render failed \\(exit 1\\)")
}

# pi_run fails soft when the binary is missing (never errors the render)
out <- pi_run("say ok", pi_bin = "pi-does-not-exist-xyz", timeout = 5)
expect_true(inherits(out, "pi_reply"))
expect_equal(as.character(out), "[pi unavailable]")
expect_equal(attr(out, "prompt"), "say ok")

# the pish engine fails the render on a non-zero exit and fences JSON on success
eng <- knitr::knit_engines$get("pish")
if (.Platform$OS.type == "unix") {
  expect_error(eng(list(code = "exit 3")), pattern = "pish render failed")

  out2 <- as.character(eng(list(code = "printf '{\"ok\":true}'")))
  expect_true(grepl("``` json", out2, fixed = TRUE))
  expect_true(grepl('"ok":true', out2, fixed = TRUE))
}

# pi_session shares one id across turns and records history
s <- pi_session(id = "fixed-test-id", pi_bin = "pi-does-not-exist-xyz", timeout = 5)
expect_equal(s$id, "fixed-test-id")
s$ask("first")
s$ask("second")
h <- s$history()
expect_equal(length(h), 2)
expect_equal(h[[1]]$prompt, "first")
expect_equal(as.character(h[[2]]$reply), "[pi unavailable]")

# pi_reply prints its lines plainly (no quotes / [1] index)
printed <- capture.output(print(structure(c("line one", "line two"), class = "pi_reply")))
expect_equal(printed, c("line one", "line two"))

# pi_run restores the working directory even when it changes it for the turn
wd <- getwd()
invisible(pi_run("hi", dir = tempdir(), pi_bin = "pi-does-not-exist-xyz", timeout = 5))
expect_equal(normalizePath(getwd()), normalizePath(wd))

# pi_stream is exported and errors cleanly on a bad binary (does not hang)
expect_true(is.function(pi_stream))
expect_error(pi_stream("hi", pi_bin = "pi-does-not-exist-xyz", timeout = 3))

# Durable chunks submit deterministic document identities and quote each reply line.
durable_calls <- list()
durable_failure <- NULL
durable_status <- "completed"
durable_transport <- function(method, params = list()) {
  durable_calls[[length(durable_calls) + 1L]] <<- list(method = method, params = params)
  if (identical(method, durable_failure)) stop("mock transport failed", call. = FALSE)
  switch(method,
    submit = list(conversationId = "conversation-1", taskId = "task-1",
                  submissionId = "submission-1"),
    wait = list(status = durable_status, reply = "First line\n\nLast line",
                error = "mock turn failed"),
    close = NULL,
    stop("Unexpected mock method: ", method)
  )
}
durable_options <- list(
  code = c("summarize", "the results"), backend = "durable",
  document = "report.Rmd", label = "summary", model = "mock-model",
  url = "ipc:///unused", transport = durable_transport
)
durable_out <- pi_eng(durable_options)
expect_true(inherits(durable_out, "knit_asis"))
expect_true(grepl("pi durable", as.character(durable_out), fixed = TRUE))
expect_true(grepl("> First line\n> \n> Last line\n", as.character(durable_out), fixed = TRUE))
expect_identical(vapply(durable_calls, `[[`, "", "method"), c("submit", "wait", "close"))
expected_id <- pi_durable_request_id("report.Rmd", "summary", "summarize the results", "mock-model")
expect_identical(durable_calls[[1L]]$params$requestId, expected_id)
expect_identical(durable_calls[[1L]]$params$model, "mock-model")
expect_identical(durable_calls[[1L]]$params$prompt, "summarize the results")
invisible(pi_eng(durable_options))
expect_identical(durable_calls[[4L]]$params$requestId, expected_id)
for (field in c("document", "label", "code", "model")) {
  changed <- durable_options
  changed[[field]] <- paste0(changed[[field]], " changed")
  durable_calls <- list()
  invisible(pi_eng(changed))
  expect_true(durable_calls[[1L]]$params$requestId != expected_id)
}

# Both chunk backend names and the package backend option select durable execution.
alias_options <- durable_options
alias_options$backend <- NULL
alias_options$pi.backend <- "durable"
expect_true(grepl("> First line", as.character(pi_eng(alias_options)), fixed = TRUE))
old_backend <- getOption("piknit.backend")
on.exit(options(piknit.backend = old_backend), add = TRUE)
options(piknit.backend = "durable")
alias_options$pi.backend <- NULL
expect_true(grepl("> First line", as.character(pi_eng(alias_options)), fixed = TRUE))
options(piknit.backend = old_backend)

# A shared agent stays open and uses the chunk identity, not its constructor defaults.
shared_agent <- pi_agent(transport = durable_transport, document = "other.Rmd",
                         label = "other", model = "other-model")
shared_options <- durable_options
shared_options$agent <- shared_agent
shared_options$transport <- function(...) stop("must reuse the agent")
durable_calls <- list()
invisible(pi_eng(shared_options))
invisible(pi_eng(shared_options))
expect_identical(vapply(durable_calls, `[[`, "", "method"), c("submit", "wait", "submit", "wait"))
expect_identical(durable_calls[[1L]]$params$requestId, expected_id)
expect_identical(durable_calls[[3L]]$params$requestId, expected_id)
expect_identical(durable_calls[[3L]]$params$conversationId, "conversation-1")
expect_identical(durable_calls[[1L]]$params$model, "mock-model")
shared_agent$close()
expect_identical(durable_calls[[5L]]$method, "close")

# knitr weaves durable output as Markdown rather than a fenced R result.
durable_calls <- list()
knit_source <- c(
  "```{pi woven, backend='durable', document='woven.Rmd', model='mock-model', transport=durable_transport}",
  "summarize the results",
  "```"
)
woven <- knitr::knit(text = knit_source, envir = environment(), quiet = TRUE)
expect_true(grepl("> First line\n> \n> Last line", woven, fixed = TRUE))
expect_false(grepl("## >", woven, fixed = TRUE))
expect_identical(durable_calls[[1L]]$params$requestId,
                 pi_durable_request_id("woven.Rmd", "woven", "summarize the results", "mock-model"))

# Transport and failed-turn errors stop rendering and close locally owned clients.
for (method in c("submit", "wait")) {
  durable_calls <- list()
  durable_failure <- method
  expect_error(pi_eng(durable_options), pattern = "mock transport failed")
  expect_identical(tail(durable_calls, 1L)[[1L]]$method, "close")
}
durable_failure <- NULL
durable_status <- "failed"
durable_calls <- list()
expect_error(pi_eng(durable_options), pattern = "Durable turn failed: mock turn failed")
expect_identical(tail(durable_calls, 1L)[[1L]]$method, "close")
expect_error(knitr::knit(text = knit_source, envir = environment(), quiet = TRUE),
             pattern = "Durable turn failed: mock turn failed")

# Errors from a shared agent leave ownership with its caller.
shared_agent <- pi_agent(transport = durable_transport)
shared_options$agent <- shared_agent
durable_calls <- list()
expect_error(pi_eng(shared_options), pattern = "mock turn failed")
expect_identical(vapply(durable_calls, `[[`, "", "method"), c("submit", "wait"))
shared_agent$close()
durable_status <- "completed"
shared_options$agent <- list()
expect_error(pi_eng(shared_options), pattern = "must be a pi_durable_agent")
invalid_backend <- durable_options
invalid_backend$backend <- "unknown"
expect_error(pi_eng(invalid_backend), pattern = "'arg' should be one of")
