# --- pi_durable_doctor(): structure and printing -----------------------------
doctor <- pi_durable_doctor()
expect_true(inherits(doctor, "pi_durable_doctor"))
expect_true(is.data.frame(doctor))
expect_identical(names(doctor), c("check", "ok", "detail"))
expect_identical(doctor$check, c("node", "pi", "pi auth", "Rducknng", "R deps", "ducknng", "npm", "node deps"))
expect_true(is.logical(doctor$ok))
expect_true(is.character(doctor$detail) && all(nzchar(doctor$detail)))
expect_true(is.character(attr(doctor, "dir")) && nzchar(attr(doctor, "dir")))
expect_identical(doctor$ok[doctor$check == "Rducknng"], requireNamespace("Rducknng", quietly = TRUE))

printed <- capture.output(res <- print(doctor))
expect_identical(res, doctor)
expect_true(grepl("^<pi_durable_doctor>", printed[[1L]]))
expect_equal(length(printed), nrow(doctor) + 1L)
expect_true(all(grepl("^\\[( OK |FAIL|SKIP)\\] ", printed[-1L])))

# Without a target model, the auth check is skipped rather than failed.
old <- options(piknit.model = NULL, piknit.provider = NULL)
expect_true(is.na(pi_durable_doctor()$ok[[3L]]))
options(old)

# An explicit empty directory reports missing Node deps and is echoed back.
empty <- tempfile("piknit-empty-")
dir.create(empty)
bare <- pi_durable_doctor(empty)
expect_false(bare$ok[bare$check == "node deps"])
expect_true(grepl("pi_durable_setup", bare$detail[bare$check == "node deps"]))
expect_identical(attr(bare, "dir"), normalizePath(empty))

# The ducknng check honours PIKNIT_DUCKNNG_EXTENSION.
fake_ext <- tempfile(fileext = ".duckdb_extension")
writeLines("not really", fake_ext)
old_env <- Sys.getenv("PIKNIT_DUCKNNG_EXTENSION", unset = NA)
Sys.setenv(PIKNIT_DUCKNNG_EXTENSION = fake_ext)
ext_row <- pi_durable_doctor(empty)
expect_true(ext_row$ok[ext_row$check == "ducknng"])
expect_identical(ext_row$detail[ext_row$check == "ducknng"], normalizePath(fake_ext))
if (is.na(old_env)) Sys.unsetenv("PIKNIT_DUCKNNG_EXTENSION") else Sys.setenv(PIKNIT_DUCKNNG_EXTENSION = old_env)

expect_error(pi_durable_doctor(dir = 1), pattern = "dir")

# --- Input validation (always runs, never spawns) ---------------------------
expect_error(pi_durable_start(db = 1), pattern = "db")
expect_error(pi_durable_start(db = ""), pattern = "db")
expect_error(pi_durable_start(model = "no-slash"), pattern = "provider/id")
expect_error(pi_durable_start(model = c("a/b", "c/d")), pattern = "model")
expect_error(pi_durable_start(model = NULL, listen = NA_character_), pattern = "listen")
expect_error(pi_durable_start(model = NULL, timeout = 0), pattern = "timeout")
expect_error(pi_durable_start(model = NULL, timeout = "5"), pattern = "timeout")
expect_error(pi_durable_start(model = NULL, extra_args = 1), pattern = "extra_args")
expect_error(pi_durable_start(model = NULL, extra_args = NA_character_), pattern = "extra_args")
if (requireNamespace("processx", quietly = TRUE)) {
  expect_error(pi_durable_start(model = NULL, dir = empty), pattern = "pi_durable_setup")
}
expect_error(pi_durable_stop("host"), pattern = "pi_durable_host")
expect_error(pi_durable_stop(list(url = "ipc:///x")), pattern = "pi_durable_host")
expect_error(pi_durable_setup(dir = NA_character_), pattern = "dir")
expect_error(piknit:::.pi_durable_extension(tempfile()), pattern = "does not exist")

# Doctor reports FAIL instead of throwing on invalid PIKNIT_DUCKNNG_EXTENSION.
old_env2 <- Sys.getenv("PIKNIT_DUCKNNG_EXTENSION", unset = NA)
Sys.setenv(PIKNIT_DUCKNNG_EXTENSION = tempfile("missing-ext-"))
bad_ext_doc <- pi_durable_doctor(empty)
expect_false(bad_ext_doc$ok[bad_ext_doc$check == "ducknng"])
if (is.na(old_env2)) Sys.unsetenv("PIKNIT_DUCKNNG_EXTENSION") else Sys.setenv(PIKNIT_DUCKNNG_EXTENSION = old_env2)

# Setup refuses to overwrite an unowned non-empty directory.
unowned <- tempfile("piknit-unowned-")
dir.create(unowned)
writeLines("keep me", file.path(unowned, "README.txt"))
expect_error(pi_durable_setup(unowned), pattern = "piknit-durable-managed")
expect_true(file.exists(file.path(unowned, "README.txt")))
unlink(unowned, recursive = TRUE)

# --- pi_durable_setup(): copy + npm, with a stub npm on PATH ------------------
if (.Platform$OS.type == "unix") {
  bin <- tempfile("piknit-bin-")
  dir.create(bin)
  record <- tempfile("npm-args-")
  writeLines(c("#!/bin/sh", sprintf("echo \"$PWD $*\" > '%s'", record),
               "exit ${PIKNIT_FAKE_NPM_STATUS:-0}"), file.path(bin, "npm"))
  Sys.chmod(file.path(bin, "npm"), "755")
  old_path <- Sys.getenv("PATH")
  Sys.setenv(PATH = paste(bin, old_path, sep = .Platform$path.sep))

  target <- tempfile("piknit-setup-")
  wd <- getwd()
  out <- pi_durable_setup(target)
  expect_identical(out, normalizePath(target))
  expect_identical(getwd(), wd)
  expect_true(file.exists(file.path(target, "src", "cli.ts")))
  expect_true(file.exists(file.path(target, "src", "host", "ducknng-endpoint.ts")))
  expect_true(file.exists(file.path(target, "package.json")))
  expect_false(dir.exists(file.path(target, "node_modules")))
  expect_false(dir.exists(file.path(target, "test")))
  call <- readLines(record)
  expect_true(grepl("--omit=dev", call, fixed = TRUE))
  lock <- file.exists(file.path(target, "package-lock.json"))
  expect_true(grepl(if (lock) " ci " else " install ", call, fixed = TRUE))
  expect_true(startsWith(call, normalizePath(target)))
  # Copied but not installed: doctor reports missing deps there.
  expect_false(piknit:::.pi_durable_ready(target))

  # Rerunning refreshes the copy (stale sources are removed).
  writeLines("stale", file.path(target, "src", "stale.ts"))
  pi_durable_setup(target)
  expect_false(file.exists(file.path(target, "src", "stale.ts")))

  Sys.setenv(PIKNIT_FAKE_NPM_STATUS = "1")
  expect_error(pi_durable_setup(target), pattern = "npm ci|npm install")
  Sys.unsetenv("PIKNIT_FAKE_NPM_STATUS")
  Sys.setenv(PATH = old_path)
}

# --- pi_durable_start()/pi_durable_stop() lifecycle, offline with --faux ----
dir <- piknit:::.pi_durable_dir()
extension <- tryCatch(piknit:::.pi_durable_extension(), error = function(e) NULL)
live <- requireNamespace("processx", quietly = TRUE) && nzchar(Sys.which("node")) &&
  piknit:::.pi_durable_ready(dir) && !is.null(extension)

if (live) {
  db <- tempfile("piknit-test-", fileext = ".duckdb")
  host <- pi_durable_start(db = db, model = NULL, extension_path = extension,
                           extra_args = "--faux")
  expect_true(inherits(host, "pi_durable_host"))
  expect_true(startsWith(host$url, "ipc://"))
  expect_identical(host$db, normalizePath(db, mustWork = FALSE))
  expect_true(host$process$is_alive())
  expect_true(file.exists(db))
  expect_identical(readLines(host$locator), host$url)
  expect_true(is.function(host$agent) && is.function(host$stop))
  shown <- capture.output(print(host))
  expect_true(grepl("running", shown[[1L]]) && grepl(host$url, shown[[1L]], fixed = TRUE))

  if (requireNamespace("Rducknng", quietly = TRUE)) {
    agent <- host$agent(document = "test.Rmd")
    reply <- agent$ask("hello durable", label = "lifecycle")
    expect_true(any(grepl("faux: hello durable", reply, fixed = TRUE)))
    agent$close()
  }

  expect_identical(pi_durable_stop(host), host)
  expect_false(host$process$is_alive())
  expect_identical(host$process$get_exit_status(), 0L)
  expect_false(file.exists(host$locator))
  expect_true(grepl("stopped", capture.output(print(host))[[1L]]))
  expect_silent(host$stop())  # idempotent

  # A restarted host reopens the same durable database.
  again <- pi_durable_start(db = db, model = NULL, extension_path = extension,
                            extra_args = "--faux")
  expect_identical(again$url, host$url)
  again$stop()
  expect_false(again$process$is_alive())

  # A host that fails to start surfaces its stderr.
  expect_error(pi_durable_start(model = NULL, extension_path = extension,
                                extra_args = "--bogus"),
               pattern = "Unknown option")
  expect_error(pi_durable_start(model = "nonexistent-provider/x", extension_path = extension),
               pattern = "Unknown provider")
}
