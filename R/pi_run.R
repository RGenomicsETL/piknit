# Build shared Pi CLI flags for pi_run(), pi_stream(), and the `pi` knitr engine.
.pi_cli_args <- function(model = NULL, provider = NULL, extension = NULL,
                         no_extensions = FALSE, session = NULL, thinking = NULL,
                         tools = NULL, exclude_tools = NULL, no_tools = FALSE,
                         no_builtin_tools = FALSE, skill = NULL, no_skills = FALSE,
                         no_mcp = FALSE, no_context_files = FALSE,
                         system_prompt = NULL, append_system_prompt = NULL,
                         session_dir = NULL, agent_dir = NULL, approve = NULL,
                         files = NULL, extra_args = character(),
                         quote = FALSE) {
  q <- if (quote) shQuote else identity
  args <- character()
  if (!is.null(provider)) args <- c(args, "--provider", q(provider))
  if (!is.null(model)) args <- c(args, "--model", q(model))
  if (!is.null(thinking)) args <- c(args, "--thinking", q(thinking))
  if (isTRUE(no_extensions)) args <- c(args, "--no-extensions")
  for (e in extension) args <- c(args, "-e", q(e))
  if (isTRUE(no_tools)) args <- c(args, "--no-tools")
  if (isTRUE(no_builtin_tools)) args <- c(args, "--no-builtin-tools")
  if (!is.null(tools)) args <- c(args, "--tools", q(paste(tools, collapse = ",")))
  if (!is.null(exclude_tools)) {
    args <- c(args, "--exclude-tools", q(paste(exclude_tools, collapse = ",")))
  }
  if (isTRUE(no_skills)) args <- c(args, "--no-skills")
  for (s in skill) args <- c(args, "--skill", q(s))
  if (isTRUE(no_mcp)) args <- c(args, "--no-mcp")
  if (isTRUE(no_context_files)) args <- c(args, "--no-context-files")
  if (!is.null(system_prompt)) args <- c(args, "--system-prompt", q(system_prompt))
  for (ap in append_system_prompt) args <- c(args, "--append-system-prompt", q(ap))
  if (!is.null(session_dir)) args <- c(args, "--session-dir", q(session_dir))
  if (!is.null(agent_dir)) args <- c(args, "--agent-dir", q(agent_dir))
  if (isTRUE(approve)) args <- c(args, "--approve")
  if (identical(approve, FALSE)) args <- c(args, "--no-approve")
  if (is.null(session)) {
    args <- c(args, "--no-session")
  } else {
    args <- c(args, "--session-id", q(session))
  }
  if (length(extra_args)) args <- c(args, as.character(extra_args))
  c(args, q(.pi_file_args(files)))
}

# Validate attachments and render them as Pi's positional `@path` arguments.
.pi_file_args <- function(files) {
  if (is.null(files)) return(character())
  if (!is.character(files) || anyNA(files)) {
    stop("`files` must be a character vector of file paths.", call. = FALSE)
  }
  missing <- files[!file.exists(files) | dir.exists(files)]
  if (length(missing)) {
    stop("`files` must be existing files; not found: ",
         paste(missing, collapse = ", "), call. = FALSE)
  }
  paste0("@", normalizePath(files))
}

#' Run one turn of a live Pi agent
#'
#' Spawns the Pi CLI in non-interactive print mode (`-p`) and returns its reply
#' as a character vector (one element per output line). This is the primitive
#' the `pi` knitr engine is built on; call it directly for scripting.
#'
#' @param prompt The user prompt (a single string).
#' @param model Model pattern or ID (supports `"provider/id"` and
#'   `"provider/id:thinking"`). Defaults to `getOption("piknit.model")`; when
#'   `NULL`, Pi uses its own configured default model.
#' @param provider Optional provider id. Defaults to `getOption("piknit.provider")`.
#'   In Pi, `--provider` requires `--model`.
#' @param extension Optional character vector of extension entrypoints, passed
#'   as repeated `-e` flags (e.g. a Pi coding-agent extension that exposes tools).
#' @param no_extensions When `TRUE`, disable extension discovery before loading
#'   explicit `extension` entrypoints.
#' @param session Optional session id. When set, turns that share the id share
#'   conversation memory (a persistent session across chunks); when `NULL`
#'   (default) the turn is ephemeral (`--no-session`). See [pi_session()].
#' @param thinking Optional thinking level (`"off"`, `"minimal"`, `"low"`,
#'   `"medium"`, `"high"`, `"xhigh"`, `"max"`).
#' @param tools Optional character vector of allowed tool names/patterns (`--tools`).
#' @param exclude_tools Optional character vector of denied tool names/patterns (`--exclude-tools`).
#' @param no_tools When `TRUE`, disable all tools (`--no-tools`).
#' @param no_builtin_tools When `TRUE`, disable built-in tools while keeping
#'   extension/custom tools (`--no-builtin-tools`).
#' @param skill Optional character vector of skill files/directories (`--skill`).
#' @param no_skills When `TRUE`, disable skill discovery (`--no-skills`).
#' @param no_mcp When `TRUE`, disable built-in MCP servers (`--no-mcp`).
#' @param no_context_files When `TRUE`, skip `AGENTS.md` / `CLAUDE.md` discovery
#'   (`--no-context-files`).
#' @param system_prompt Optional replacement system prompt (`--system-prompt`).
#' @param append_system_prompt Optional character vector appended to the system
#'   prompt (`--append-system-prompt`).
#' @param session_dir Optional directory for session storage (`--session-dir`).
#' @param agent_dir Optional config directory for settings/auth (`--agent-dir`).
#' @param approve Optional logical: `TRUE` passes `--approve`, `FALSE` passes
#'   `--no-approve`.
#' @param files Optional character vector of files to attach to the prompt
#'   (text or images), passed as Pi's positional `@path` arguments.
#' @param extra_args Optional character vector of additional raw CLI arguments.
#' @param timeout Seconds before the turn is killed (default 300).
#' @param dir Project root to start the agent in (its working directory). pi
#'   treats the working directory as the project root, so `dir` is what scopes
#'   the agent's file tools, and `extension`/skill/manifest paths are resolved
#'   relative to it. The working directory is restored afterwards. `NULL`
#'   (default) runs in the current directory.
#' @param pi_bin Path to the pi binary (default resolves `piknit.bin` /
#'   `PIKNIT_PI` / "pi").
#' @return A [pi_reply] — the agent's reply lines (a character vector with a
#'   plain-printing method), carrying `prompt` and `model` as attributes. On
#'   spawn failure the reply is the single line `"[pi unavailable]"`.
#' @seealso [pi_session()] for multi-turn continuity.
#' @export
#' @examples
#' \dontrun{
#' pi_run("List the files in this directory and summarize them.")
#' }
pi_run <- function(prompt, model = NULL, provider = NULL, extension = NULL,
                   no_extensions = FALSE, session = NULL, thinking = NULL,
                   tools = NULL, exclude_tools = NULL, no_tools = FALSE,
                   no_builtin_tools = FALSE, skill = NULL, no_skills = FALSE,
                   no_mcp = FALSE, no_context_files = FALSE,
                   system_prompt = NULL, append_system_prompt = NULL,
                   session_dir = NULL, agent_dir = NULL, approve = NULL,
                   files = NULL, extra_args = character(), timeout = 300,
                   dir = NULL, pi_bin = .pi_bin()) {
  if (!is.null(dir)) {
    old <- setwd(dir)               # pi uses the working directory as its project root
    on.exit(setwd(old), add = TRUE)
  }
  model <- model %||% getOption("piknit.model")
  provider <- provider %||% getOption("piknit.provider")
  args <- .pi_cli_args(
    model = model, provider = provider, extension = extension,
    no_extensions = no_extensions, session = session, thinking = thinking,
    tools = tools, exclude_tools = exclude_tools, no_tools = no_tools,
    no_builtin_tools = no_builtin_tools, skill = skill, no_skills = no_skills,
    no_mcp = no_mcp, no_context_files = no_context_files,
    system_prompt = system_prompt, append_system_prompt = append_system_prompt,
    session_dir = session_dir, agent_dir = agent_dir, approve = approve,
    files = files, extra_args = extra_args, quote = TRUE
  )
  # system2 with stdout/stderr = TRUE captures via a shell, which pastes args
  # unquoted; shQuote keeps a prompt with (), quotes, etc. from breaking it.
  args <- c(args, "-p", shQuote(prompt))
  out <- tryCatch(
    system2(pi_bin, args, stdout = TRUE, stderr = TRUE, timeout = timeout),
    error = function(e) "[pi unavailable]"
  )
  new_pi_reply(out, prompt = prompt, model = model)
}
