# CLI maintenance wrapper tests using a tiny fake pi shell script (no network).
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
expect_error(pi_auth_check(pi_bin = fake_pi), pattern = "provider")

unlink(fake_pi)
