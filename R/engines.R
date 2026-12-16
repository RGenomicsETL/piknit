# The `pi` engine: run a live agent turn, weave the shown command + reply blockquote.
.pi_engine <- function(options) {
  prompt <- paste(options$code, collapse = " ")
  model <- options$model %||% getOption("piknit.model")
  backend <- options$backend %||% options$pi.backend %||% getOption("piknit.backend", "cli")
  backend <- match.arg(backend, c("cli", "durable"))
  if (backend == "durable") return(.pi_durable_engine(options, prompt, model))
  provider <- options$provider %||% getOption("piknit.provider")
  args <- .pi_cli_args(
    model = model,
    provider = provider,
    extension = options$extension,
    no_extensions = isTRUE(options$no_extensions),
    session = options$session,
    thinking = options$thinking,
    tools = options$tools,
    exclude_tools = options$exclude_tools,
    no_tools = isTRUE(options$no_tools),
    no_builtin_tools = isTRUE(options$no_builtin_tools),
    skill = options$skill,
    no_skills = isTRUE(options$no_skills),
    no_mcp = isTRUE(options$no_mcp),
    no_context_files = isTRUE(options$no_context_files),
    system_prompt = options$system_prompt,
    append_system_prompt = options$append_system_prompt,
    session_dir = options$session_dir,
    agent_dir = options$agent_dir,
    approve = options$approve,
    extra_args = options$extra_args %||% character(),
    quote = TRUE
  )
  command <- paste(c(shQuote(.pi_bin()), args, "-p"), collapse = " ")
  if (!is.null(options$dir)) {
    command <- paste0("cd ", shQuote(options$dir), " && ", command)
  }
  cmd <- paste0("``` sh\n", command, " \\\n", wrap_prompt(prompt), "\n```\n\n")
  # Where the agent is not on PATH (e.g. CI), don't fail or emit noise: show the
  # command with a note. The document still builds; only the live reply is absent.
  if (!nzchar(Sys.which(.pi_bin()))) {
    return(knitr::asis_output(paste0(cmd, "> *(pi not on PATH -- not run in this environment)*\n")))
  }
  out <- pi_run(
    prompt,
    model = model,
    provider = provider,
    extension = options$extension,
    no_extensions = isTRUE(options$no_extensions),
    session = options$session,
    thinking = options$thinking,
    tools = options$tools,
    exclude_tools = options$exclude_tools,
    no_tools = isTRUE(options$no_tools),
    no_builtin_tools = isTRUE(options$no_builtin_tools),
    skill = options$skill,
    no_skills = isTRUE(options$no_skills),
    no_mcp = isTRUE(options$no_mcp),
    no_context_files = isTRUE(options$no_context_files),
    system_prompt = options$system_prompt,
    append_system_prompt = options$append_system_prompt,
    session_dir = options$session_dir,
    agent_dir = options$agent_dir,
    approve = options$approve,
    extra_args = options$extra_args %||% character(),
    timeout = options$timeout %||% 300,
    dir = options$dir
  )
  status <- attr(out, "status", exact = TRUE)
  if (!is.null(status) && status != 0) {
    stop(
      "pi render failed (exit ", status, "):\n",
      paste(as.character(out), collapse = "\n"),
      call. = FALSE
    )
  }
  reply <- paste0("> ", gsub("\n", "\n> ", paste(out, collapse = "\n")))
  knitr::asis_output(paste0(cmd, reply, "\n"))
}

# Durable chunks use the document identity even when sharing an existing agent.
.pi_durable_engine <- function(options, prompt, model) {
  document <- options$document %||% knitr::current_input() %||% "console"
  label <- options$label %||% "ask"
  request_id <- pi_durable_request_id(document, label, prompt, model)
  agent <- options$agent
  if (is.null(agent)) {
    agent <- pi_agent(
      backend = "durable",
      url = options$url %||% getOption("piknit.durable.url"),
      transport = options$transport,
      document = document, label = label, model = model
    )
    on.exit(agent$close(), add = TRUE)
  } else if (!inherits(agent, "pi_durable_agent")) {
    stop("`agent` must be a pi_durable_agent for durable chunks.", call. = FALSE)
  }
  out <- agent$ask(prompt, request_id = request_id, model = model)
  model_flag <- if (!is.null(model)) paste0(" --model ", shQuote(model)) else ""
  header <- paste0("``` text\npi durable", model_flag, "\n```\n\n")
  reply <- paste0("> ", gsub("\n", "\n> ", paste(out, collapse = "\n")))
  knitr::asis_output(paste0(header, reply, "\n"))
}

# The `pish` engine: run a shell command fail-loud, JSON-fence JSON output.
.pish_engine <- function(options) {
  cmd <- paste(options$code, collapse = " ")
  if (identical(options$eval, FALSE)) {
    return(knitr::asis_output(paste0("``` sh\n", cmd, "\n```\n")))
  }
  out <- suppressWarnings(system(paste(cmd, "2>&1"), intern = TRUE))
  status <- attr(out, "status")
  txt <- paste(out, collapse = "\n")
  if (!is.null(status) && status != 0) {
    stop("pish render failed (exit ", status, "): ", cmd, "\n", txt, call. = FALSE)
  }
  lang <- if (grepl("^\\s*[\\[{]", txt)) "json" else ""
  knitr::asis_output(paste0("``` sh\n", cmd, "\n```\n\n``` ", lang, "\n", txt, "\n```\n"))
}

#' Register piknit's knitr engines
#'
#' Registers the `pi` and `pish` engines with knitr. Called automatically from
#' `.onLoad`, so `library(piknit)` is enough; exported for manual
#' re-registration (e.g. after another package overwrites an engine name).
#'
#' @return Invisibly `TRUE`.
#' @export
register_engines <- function() {
  knitr::knit_engines$set(pi = .pi_engine)
  knitr::knit_engines$set(pish = .pish_engine)
  invisible(TRUE)
}

.onLoad <- function(libname, pkgname) {
  if (requireNamespace("knitr", quietly = TRUE)) register_engines()
}
