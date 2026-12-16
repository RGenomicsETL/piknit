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
