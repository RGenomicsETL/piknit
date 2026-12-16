# Tests for R-authored Pi extensions (pi_command, pi_extension, dispatch, shim)

cmd_echo <- pi_command(
  fn = function(args) paste0("echo:", args),
  name = "/r-echo",
  description = "Echo arguments from R"
)
expect_identical(cmd_echo$name, "r-echo")
expect_identical(cmd_echo$description, "Echo arguments from R")
expect_error(pi_command("not_fn", "x"), pattern = "function")
expect_error(pi_command(function(x) x, "///"), pattern = "non-empty")

tool_add <- pi_tool(
  fn = function(a, b) as.numeric(a) + as.numeric(b),
  name = "r_add",
  description = "Add two numbers in R",
  params = pi_type_object(a = pi_type_number("a"), b = pi_type_number("b"))
)
tool_boom <- pi_tool(
  fn = function() stop("kaboom from R"),
  name = "r_boom",
  description = "Always errors"
)

ext <- pi_extension(
  name = "demo-r-ext",
  description = "Demo R extension",
  tools = list(tool_add, tool_boom),
  commands = cmd_echo,
  sections = c(domain = "Always answer concisely.")
)
expect_true(inherits(ext, "pi_extension"))
expect_identical(names(ext$tools), c("r_add", "r_boom"))
expect_identical(names(ext$commands), "r-echo")
expect_identical(ext$sections$domain, "Always answer concisely.")

# Dispatch tool success
res_add <- pi_extension_dispatch(ext, list(type = "tool", name = "r_add", params = list(a = 2, b = 40)))
expect_true(isTRUE(res_add$ok))
expect_identical(res_add$text, "42")

# Dispatch tool R error bubbles cleanly as ok = FALSE
res_boom <- pi_extension_dispatch(ext, list(type = "tool", name = "r_boom", params = list()))
expect_false(isTRUE(res_boom$ok))
expect_identical(res_boom$error, "kaboom from R")

# Dispatch command success (leading / stripped)
res_cmd <- pi_extension_dispatch(ext, list(type = "command", name = "/r-echo", args = "hello"))
expect_true(isTRUE(res_cmd$ok))
expect_identical(res_cmd$text, "echo:hello")

# Dispatch unknown tool / command
expect_false(pi_extension_dispatch(ext, list(type = "tool", name = "nope"))$ok)
expect_false(pi_extension_dispatch(ext, list(type = "command", name = "nope"))$ok)

# Local R extension command on durable agent$slash() runs without transport call
transport_called <- FALSE
fake_transport <- function(method, params = list()) {
  transport_called <<- TRUE
  list()
}
ag <- pi_agent(backend = "durable", transport = fake_transport, commands = ext$commands)
out <- ag$slash("r-echo", "local-test")
expect_false(transport_called)
expect_identical(as.character(out), "echo:local-test")

# Duplicate validation
expect_error(pi_extension("dup", tools = list(tool_add, tool_add)), pattern = "Duplicate tool")
expect_error(pi_extension("dup", commands = list(cmd_echo, cmd_echo)), pattern = "Duplicate command")
expect_error(pi_extension("badsec", sections = c("unnamed")), pattern = "named")

# Shim generation (using fake node_dir + ducknng file so no runtime deps required)
if (requireNamespace("jsonlite", quietly = TRUE)) {
  fake_dir <- tempfile("fake-node-")
  dir.create(file.path(fake_dir, "node_modules", "@duckdb", "node-api", "lib"), recursive = TRUE)
  writeLines("module.exports = {};", file.path(fake_dir, "node_modules", "@duckdb", "node-api", "lib", "index.js"))
  fake_ext <- tempfile("fake-ducknng-", fileext = ".duckdb_extension")
  writeLines("stub", fake_ext)
  shim_path <- tempfile("shim-", fileext = ".ts")
  written <- pi_extension_write_shim(ext, "ipc:///tmp/test.ipc", path = shim_path,
                                     node_dir = fake_dir, ducknng_path = fake_ext)
  expect_true(file.exists(written))
  src <- paste(readLines(written), collapse = "\n")
  expect_true(grepl("r_add", src, fixed = TRUE))
  expect_true(grepl("r-echo", src, fixed = TRUE))
  expect_true(grepl("pi.registerTool", src, fixed = TRUE))
  expect_true(grepl("pi.registerCommand", src, fixed = TRUE))
  unlink(c(shim_path, fake_ext), force = TRUE)
  unlink(fake_dir, recursive = TRUE, force = TRUE)
}

# pi_image() and pi_extension_workspace() tests
if (requireNamespace("jsonlite", quietly = TRUE)) {
  ws <- new.env(parent = globalenv())
  ws$df <- data.frame(x = 1:10, y = (1:10) * 2)
  pdir <- tempfile("piknit-plots-")
  rext <- pi_extension_workspace(envir = ws, plot_dir = pdir)
  expect_true(inherits(rext, "pi_extension"))
  expect_identical(names(rext$tools), c("r_ls", "r_eval", "r_plot"))
  expect_identical(names(rext$commands), "r-ls")

  ls_res <- pi_extension_dispatch(rext, list(type = "tool", name = "r_ls", params = list()))
  expect_true(isTRUE(ls_res$ok))
  expect_true(grepl("df: data.frame \\[10x2\\]", ls_res$text))

  ev_res <- pi_extension_dispatch(rext, list(type = "tool", name = "r_eval",
                                             params = list(code = "fit <- lm(y ~ x, data = df); coef(fit)[['x']]")))
  expect_true(isTRUE(ev_res$ok))
  expect_true(grepl("2", ev_res$text, fixed = TRUE))
  expect_true(exists("fit", envir = ws, inherits = FALSE))

  if (capabilities("png")) {
    pl_res <- pi_extension_dispatch(rext, list(type = "tool", name = "r_plot",
                                               params = list(code = "plot(df$x, df$y)", filename = "scatter.png")))
    expect_true(isTRUE(pl_res$ok))
    expect_true(file.exists(file.path(pdir, "scatter.png")))
    expect_true(is.list(pl_res$content))
    expect_identical(pl_res$content[[2L]]$type, "image")
    expect_identical(pl_res$content[[2L]]$mimeType, "image/png")
    expect_true(nzchar(pl_res$content[[2L]]$data))

    # Durable pi_tool_dispatch wire format carries __piknit_content
    reg <- pi_tool_registry(rext$tools)
    wired <- pi_tool_dispatch(reg, list(name = "r_plot", args = list(code = "plot(1:3)")))
    expect_true(isTRUE(wired$ok))
    expect_true(is.list(wired$value[["__piknit_content"]]))
    expect_identical(wired$value[["__piknit_content"]][[2L]]$type, "image")

    # Multi-image + text list return from any custom pi_tool()
    multi_tool <- pi_tool(
      fn = function() list("Two views:", pi_image(file.path(pdir, "scatter.png")),
                           pi_image(file.path(pdir, "scatter.png"), caption = "second")),
      name = "multi_img",
      description = "Return text and two images"
    )
    multi_ext <- pi_extension("multi", tools = multi_tool)
    m_res <- pi_extension_dispatch(multi_ext, list(type = "tool", name = "multi_img", params = list()))
    expect_true(isTRUE(m_res$ok))
    expect_equal(length(m_res$content), 4L)
    expect_identical(vapply(m_res$content, `[[`, character(1), "type"),
                     c("text", "image", "text", "image"))
  }
  unlink(pdir, recursive = TRUE)
}

# Scoped envir + subprocess worker isolation + hard wall-clock timeout tests
state_env <- new.env(parent = emptyenv())
state_env$tag <- "scoped-ok"
ext_scoped <- pi_extension("scoped", tools = tool_add, envir = state_env, worker = "local", timeout = 30)
expect_identical(ext_scoped$envir$tag, "scoped-ok")
expect_identical(ext_scoped$worker, "local")
expect_equal(ext_scoped$timeout, 30)

if (requireNamespace("processx", quietly = TRUE)) {
  t_pid <- pi_tool(
    fn = function() Sys.getpid(),
    name = "get_pid",
    description = "Return worker PID"
  )
  t_slow <- pi_tool(
    fn = function() { Sys.sleep(5); "late" },
    name = "slow_op",
    description = "Sleeps past timeout"
  )
  ext_sub <- pi_extension("sub-ext", tools = list(t_pid, t_slow, tool_boom),
                          worker = "subprocess", timeout = 0.5)
  pid_res <- pi_extension_dispatch(ext_sub, list(type = "tool", name = "get_pid", params = list()))
  expect_true(isTRUE(pid_res$ok))
  expect_false(identical(as.integer(pid_res$text), Sys.getpid()))

  # Error inside subprocess bubbles cleanly
  err_res <- pi_extension_dispatch(ext_sub, list(type = "tool", name = "r_boom", params = list()))
  expect_false(isTRUE(err_res$ok))
  expect_identical(err_res$error, "kaboom from R")

  # Hard wall timeout kills subprocess cleanly
  to_res <- pi_extension_dispatch(ext_sub, list(type = "tool", name = "slow_op", params = list()))
  expect_false(isTRUE(to_res$ok))
  expect_true(grepl("timed out", to_res$error, fixed = TRUE))

  # pi_tool_registry preserves worker & timeout for durable pi_tool_dispatch()
  reg_sub <- pi_tool_registry(ext_sub$tools)
  expect_identical(reg_sub$get_pid$worker, "subprocess")
  d_res <- pi_tool_dispatch(reg_sub, list(name = "get_pid", args = list()))
  expect_true(isTRUE(d_res$ok))
  expect_false(identical(as.integer(d_res$value), Sys.getpid()))
}

# Custom runner function (future/mirai/custom adapter)
custom_called <- FALSE
ext_custom <- pi_extension(
  "custom-worker",
  tools = tool_add,
  worker = function(fn, params, timeout) {
    custom_called <<- TRUE
    do.call(fn, params)
  }
)
c_res <- pi_extension_dispatch(ext_custom, list(type = "tool", name = "r_add", params = list(a = 5, b = 7)))
expect_true(custom_called)
expect_true(isTRUE(c_res$ok))
expect_identical(c_res$text, "12")

# Session-level execution policy via options(piknit.worker = ...)
opt_called <- FALSE
old_opt <- options(piknit.worker = function(fn, params, timeout) {
  opt_called <<- TRUE
  do.call(fn, params)
})
ext_default <- pi_extension("policy-ext", tools = tool_add)
p_res <- pi_extension_dispatch(ext_default, list(type = "tool", name = "r_add", params = list(a = 1, b = 2)))
options(old_opt)
expect_true(opt_called)
expect_identical(p_res$text, "3")

# pi_tool_from_fn() tests
sample_fn <- function(x, scale = 2.5, verbose = FALSE, method = c("ols", "robust"), ...) {
  method <- match.arg(method)
  list(x = x, scale = scale, verbose = verbose, method = method)
}
auto_tool <- pi_tool_from_fn(sample_fn)
expect_true(inherits(auto_tool, "pi_tool"))
expect_identical(auto_tool$name, "sample_fn")
expect_identical(auto_tool$params$required, list("x"))
expect_identical(auto_tool$params$properties$scale$type, "number")
expect_identical(auto_tool$params$properties$verbose$type, "boolean")
expect_identical(auto_tool$params$properties$method$enum, list("ols", "robust"))

# Package Rd extraction on piknit's own exported function
rd_tool <- pi_tool_from_fn(piknit::pi_durable_request_id)
expect_identical(rd_tool$name, "pi_durable_request_id")
expect_true(nzchar(rd_tool$description))
expect_true(all(c("document", "label", "prompt") %in% unlist(rd_tool$params$required)))

# pi_chat() REPL test with injected read_line (no TTY)
chat_log <- character(0)
chat_agent <- pi_agent("durable", conversation_id = 1L, transport = function(method, params = list()) {
  chat_log <<- c(chat_log, method)
  if (method == "submit") return(list(conversationId = 1L, submissionId = 1L))
  if (method == "wait") return(list(status = "completed", reply = "hi back"))
  if (method == "rename") return(list(conversationId = 1L, name = params$name))
  if (method == "compact") return(list(conversationId = 1L, taskId = 5L))
  if (method == "sessions") return(list(items = list(list(conversationId = 1L, name = "demo")), `next` = NULL))
  list()
})
inputs <- c("hello", "/rename demo", "/compact", "/resume demo", "/quit")
idx <- 0L
fake_read <- function(prompt) {
  idx <<- idx + 1L
  if (idx > length(inputs)) return(NA_character_)
  inputs[[idx]]
}
out_lines <- utils::capture.output(
  pi_chat(agent = chat_agent, read_line = fake_read, on_delta = function(d) cat(d))
)
expect_true(any(grepl("hi back", out_lines, fixed = TRUE)))
expect_true(any(grepl("renamed to demo", out_lines, fixed = TRUE)))
expect_true(any(grepl("Compaction scheduled", out_lines, fixed = TRUE)))
expect_true(any(grepl("Resumed session 1", out_lines, fixed = TRUE)))
expect_true(all(c("submit", "wait", "rename", "compact", "sessions") %in% chat_log))
chat_agent$close()
