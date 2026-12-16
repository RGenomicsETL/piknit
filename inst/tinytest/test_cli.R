# Platform-independent validation & durable agent$slash() stub
expect_error(pi_auth_check(), pattern = "provider")

got_prompt <- NULL
fake_transport <- function(method, params = list()) {
  if (method == "submit") {
    got_prompt <<- params$prompt
    return(list(conversationId = "c1", submissionId = "s1"))
  }
  if (method == "wait") return(list(status = "completed", reply = "ok"))
  list()
}
dur_ag <- pi_agent(backend = "durable", transport = fake_transport)
expect_identical(as.character(dur_ag$slash("ste-check", "README.md")), "ok")
expect_identical(got_prompt, "/ste-check README.md")

# CLI & RPC wrapper tests using POSIX fake pi shell scripts (no network).
if (.Platform$OS.type == "unix") {
  fake_pi <- tempfile("fake-pi-")
  writeLines(c(
    "#!/bin/sh",
    'if [ "$1" = "auth" ] && [ "$2" = "check" ]; then',
    '  echo \'{"status":"ready","provider":"openai-codex","authType":"oauth"}\'',
    "  exit 0",
    "fi",
    'if [ "$1" = "fail" ]; then',
    '  echo "boom" >&2',
    "  exit 2",
    "fi",
    'printf "%s\\n" "$*"'
  ), fake_pi)
  Sys.chmod(fake_pi, "0755")

  expect_identical(pi_list(pi_bin = fake_pi), "list")
  expect_identical(pi_install("pi-ducknng", local = TRUE, pi_bin = fake_pi), "install pi-ducknng -l")
  expect_identical(pi_remove("pi-ducknng", pi_bin = fake_pi), "remove pi-ducknng")
  expect_identical(pi_update("self", pi_bin = fake_pi), "update self")
  expect_identical(pi_models("sol", pi_bin = fake_pi), "--list-models sol")

  chk <- pi_auth_check(provider = "openai-codex", pi_bin = fake_pi)
  expect_identical(chk$status, "ready")
  expect_identical(chk$provider, "openai-codex")

  expect_error(pi_cli("fail", pi_bin = fake_pi), pattern = "exit 2")

  if (requireNamespace("processx", quietly = TRUE) &&
      requireNamespace("jsonlite", quietly = TRUE)) {
    rpc_pi <- tempfile("fake-rpc-pi-")
    writeLines(c(
      "#!/bin/sh",
      "IFS= read -r line",
      'case "$line" in',
      '  *"get_commands"*)',
      '    echo \'{"id":"1","type":"response","command":"get_commands","success":true,"data":{"commands":[{"name":"cache","description":"Show cache stats","source":"extension","sourceInfo":{"path":"/ext/cache.ts"}},{"name":"skill:no-ghosts","description":"Keep edit history out","source":"skill","sourceInfo":{"path":"/skills/no-ghosts/SKILL.md"}}]}}\'',
      "    ;;",
      '  *"get_state"*)',
      '    echo \'{"id":"1","type":"response","command":"get_state","success":true,"data":{"model":{"id":"gpt-5.6-sol","provider":"openai-codex"},"thinkingLevel":"xhigh"}}\'',
      "    ;;",
      '  *"/cache"*)',
      '    echo \'{"type":"extension_ui_request","id":"n1","method":"notify","message":"Cache: 0 misses","notifyType":"info"}\'',
      '    echo \'{"id":"1","type":"response","command":"prompt","success":true,"data":{"disposition":"handled"}}\'',
      "    ;;",
      '  *"/skill:no-ghosts"*)',
      '    echo \'{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"Clean prose."}}\'',
      '    echo \'{"type":"agent_end"}\'',
      "    ;;",
      "esac"
    ), rpc_pi)
    Sys.chmod(rpc_pi, "0755")

    cmds <- pi_commands(pi_bin = rpc_pi)
    expect_equal(nrow(cmds), 2L)
    expect_identical(cmds$command, c("/cache", "/skill:no-ghosts"))
    expect_identical(cmds$source, c("extension", "skill"))

    skills <- pi_skills(pi_bin = rpc_pi)
    expect_equal(nrow(skills), 1L)
    expect_identical(skills$command, "/skill:no-ghosts")

    filtered <- pi_commands(pattern = "cache", pi_bin = rpc_pi)
    expect_equal(nrow(filtered), 1L)
    expect_identical(filtered$name, "cache")

    st <- pi_state(pi_bin = rpc_pi)
    expect_identical(st$model$id, "gpt-5.6-sol")
    expect_identical(st$thinkingLevel, "xhigh")

    out_cache <- pi_slash("cache", pi_bin = rpc_pi)
    expect_identical(as.character(out_cache), "Cache: 0 misses")

    seen <- character(0)
    out_skill <- pi_slash("/skill:no-ghosts", "README.md",
                          on_delta = function(d) seen <<- c(seen, d),
                          pi_bin = rpc_pi)
    expect_identical(as.character(out_skill), "Clean prose.")
    expect_identical(seen, "Clean prose.")

    cli_ag <- pi_agent(backend = "cli", pi_bin = rpc_pi)
    expect_identical(as.character(cli_ag$slash("cache")), "Cache: 0 misses")

    # Interactive extension_ui_request -> extension_ui_response round-trip
    ui_pi <- tempfile("fake-ui-pi-")
    writeLines(c(
      "#!/bin/sh",
      "IFS= read -r prompt_line",
      'echo \'{"type":"extension_ui_request","id":"u1","method":"confirm","title":"Proceed?"}\'',
      "IFS= read -r resp_line",
      'case "$resp_line" in',
      '  *"\\"confirmed\\":true"*) echo \'{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"CONFIRMED"}}\' ;;',
      '  *"\\"cancelled\\":true"*) echo \'{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"CANCELLED"}}\' ;;',
      '  *) echo \'{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"OTHER"}}\' ;;',
      "esac",
      'echo \'{"type":"agent_end"}\''
    ), ui_pi)
    Sys.chmod(ui_pi, "0755")

    ui_yes <- pi_stream("do it", on_delta = NULL,
                        on_ui = function(req) identical(req$method, "confirm"),
                        pi_bin = ui_pi)
    expect_identical(as.character(ui_yes), "CONFIRMED")

    # Non-interactive with on_ui = NULL auto-cancels instead of stalling
    if (!interactive()) {
      ui_cancel <- pi_stream("do it", on_delta = NULL, pi_bin = ui_pi)
      expect_identical(as.character(ui_cancel), "CANCELLED")
    }

    unlink(c(rpc_pi, ui_pi))
  }

  unlink(fake_pi)
}
