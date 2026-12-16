check_wrapped_prompt <- function(prompt, width) {
  wrapped <- wrap_prompt(prompt, width = width)
  if (.Platform$OS.type == "unix" && nzchar(Sys.which("sh"))) {
    script <- tempfile(fileext = ".sh")
    on.exit(unlink(script), add = TRUE)
    writeLines(c(
      "#!/bin/sh",
      paste0("set -- ", wrapped),
      '[ "$#" -eq 1 ] || exit 10',
      paste0('[ "$1" = ', shQuote(prompt, type = "sh"), ' ] || exit 11')
    ), script)
    expect_equal(system2("sh", script), 0L)
  }
  wrapped
}

# A wrapped prompt remains exactly one shell argument.
prompt <- "count the variants by consequence in the manifest"
w <- check_wrapped_prompt(prompt, width = 24)
expect_true(grepl("printf %s", w, fixed = TRUE))
expect_true(grepl("\\\n", w))

# Shell metacharacters and both quote styles survive unchanged.
check_wrapped_prompt("It's \"quoted\" with $HOME and (parentheses)", width = 16)

# A single short prompt remains one quoted shell word.
expect_equal(wrap_prompt("hello", width = 56), paste0("  ", shQuote("hello", type = "sh")))
check_wrapped_prompt("hello", width = 56)

# piknit:::.pi_cli_args() maps options to Pi CLI flags, ephemeral unless a session is set.
args <- piknit:::.pi_cli_args(model = "faux-1", provider = "faux", tools = c("read", "bash"),
                     no_mcp = TRUE, approve = FALSE)
expect_equal(args, c("--provider", "faux", "--model", "faux-1", "--tools", "read,bash",
                     "--no-mcp", "--no-approve", "--no-session"))
expect_equal(piknit:::.pi_cli_args(session = "s1"), c("--session-id", "s1"))
expect_equal(piknit:::.pi_cli_args(system_prompt = "be brief", quote = TRUE),
             c("--system-prompt", shQuote("be brief"), "--no-session"))

# files = ... become trailing `@path` arguments, after extra_args.
f1 <- tempfile(fileext = ".txt"); f2 <- tempfile(fileext = ".png")
writeLines("hello", f1); writeBin(as.raw(1:4), f2)
args <- piknit:::.pi_cli_args(files = c(f1, f2), extra_args = "--verbose")
expect_equal(args, c("--no-session", "--verbose",
                     paste0("@", normalizePath(c(f1, f2)))))
quoted <- piknit:::.pi_cli_args(files = f1, quote = TRUE)
expect_equal(quoted[length(quoted)], shQuote(paste0("@", normalizePath(f1))))
expect_equal(piknit:::.pi_file_args(NULL), character())

# Missing paths, directories, and non-character input fail before spawning pi.
expect_error(piknit:::.pi_cli_args(files = c(f1, "no/such/file.txt")), "no/such/file.txt", fixed = TRUE)
expect_error(piknit:::.pi_file_args(tempdir()), "must be existing files")
expect_error(piknit:::.pi_file_args(1), "character vector")
expect_error(pi_run("hi", files = "no/such/file.txt", pi_bin = "false"), "not found")
unlink(c(f1, f2))
