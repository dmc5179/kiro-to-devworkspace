#!/usr/bin/env bats
#
# Offline tests for scripts/collect-evidence.sh.
#
# Uses the stub `oc` in test/stubs/ (serving the fixtures in
# test/fixtures/collect-evidence/ and logging every invocation to $OC_LOG).
#
# Run with: bats test/collect-evidence.bats

SCRIPT="$BATS_TEST_DIRNAME/../scripts/collect-evidence.sh"

setup() {
  TEST_TMP="$(mktemp -d /tmp/opencode/collect-evidence.XXXXXX)"
  export OC_LOG="$TEST_TMP/oc-calls.log"
  : > "$OC_LOG"
  # Put the stub `oc` first on PATH for this test.
  export PATH="$BATS_TEST_DIRNAME/stubs:$PATH"
}

teardown() {
  rm -rf "$TEST_TMP"
}

collect() { # <outdir>  (runs the script against the stub cluster)
  run bash "$SCRIPT" -n test-ns -w kiro-workspace -o "$1"
}

@test "--help exits 0 and shows usage" {
  run bash "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
  [[ "$output" == *"-n <namespace>"* ]]
}

@test "a missing DevWorkspace exits non-zero with a clear message" {
  run env OC_DEVWORKSPACE_NOTFOUND=1 bash "$SCRIPT" -n test-ns -w nope -o "$TEST_TMP/out"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not found"* ]]
  [[ "$output" == *"nope"* ]]
}

@test "outdir is created with all evidence files" {
  collect "$TEST_TMP/out"
  [ "$status" -eq 0 ]
  for f in devworkspace.yaml pod.yaml events.txt id.txt ps.txt \
           kiro-server.txt home.txt token-presence.txt limits.txt summary.md; do
    [ -f "$TEST_TMP/out/$f" ] || fail "missing evidence file: $f"
  done
}

@test "summary.md records the restricted-v2 SCC and the main container" {
  collect "$TEST_TMP/out"
  [ "$status" -eq 0 ]
  grep -q 'restricted-v2' "$TEST_TMP/out/summary.md"
  # main container = the udi component (mountSources: true), not che-gateway
  grep -q 'udi (component with mountSources: true)' "$TEST_TMP/out/summary.md"
}

@test "env var SOME_TOKEN is redacted in devworkspace.yaml and pod.yaml" {
  collect "$TEST_TMP/out"
  [ "$status" -eq 0 ]
  ! grep -q 'super-secret-value-123' "$TEST_TMP/out/devworkspace.yaml"
  ! grep -q 'super-secret-value-123' "$TEST_TMP/out/pod.yaml"
  grep -q '<redacted>' "$TEST_TMP/out/devworkspace.yaml"
  grep -q '<redacted>' "$TEST_TMP/out/pod.yaml"
  # the variable NAME survives; only the value is redacted
  grep -q 'name: SOME_TOKEN' "$TEST_TMP/out/devworkspace.yaml"
  grep -q 'name: SOME_TOKEN' "$TEST_TMP/out/pod.yaml"
}

@test "the REH --connection-token is redacted in ps.txt" {
  collect "$TEST_TMP/out"
  [ "$status" -eq 0 ]
  ! grep -q '555555555555' "$TEST_TMP/out/ps.txt"
  grep -q '<redacted>' "$TEST_TMP/out/ps.txt"
}

@test "the Kiro token file is never read (no cat/base64/sha next to kiro-auth-token)" {
  collect "$TEST_TMP/out"
  [ "$status" -eq 0 ]
  [ -s "$OC_LOG" ]
  # The stub logs every oc invocation, including the exec payloads. Assert no
  # logged command combines a file-reading program with the token path.
  run grep -Ei '(cat|base64|sha).*kiro-auth-token|kiro-auth-token.*(cat|base64|sha)' "$OC_LOG"
  [ "$status" -ne 0 ]
  # ...and the metadata-only check did actually run via stat
  grep -q 'kiro-auth-token' "$OC_LOG"
  grep -q 'stat -c' "$OC_LOG"
  # the collected file holds metadata only, never file contents
  grep -q 'mode=600' "$TEST_TMP/out/token-presence.txt"
}

@test "a failing exec is recorded as WARN and the run still succeeds" {
  export OC_EXEC_FAIL="ps -eo"
  collect "$TEST_TMP/out"
  [ "$status" -eq 0 ]
  grep -q 'WARN' "$TEST_TMP/out/summary.md"
  grep -q 'exec failed (see ps.txt.err)' "$TEST_TMP/out/summary.md"
  [ -f "$TEST_TMP/out/ps.txt.err" ]
  [ -f "$TEST_TMP/out/home.txt" ]   # the other execs still ran
  unset OC_EXEC_FAIL
}

@test "default outdir is docs/evidence/<UTC timestamp>-<workspace>[-<label>]" {
  cd "$TEST_TMP"
  run bash "$SCRIPT" -n test-ns -w kiro-workspace
  [ "$status" -eq 0 ]
  local plain labelled
  plain="$(find "$TEST_TMP/docs/evidence" -maxdepth 1 -type d -name '*-kiro-workspace' | head -1)"
  [ -n "$plain" ]
  [[ "$plain" =~ docs/evidence/[0-9]{8}T[0-9]{6}Z-kiro-workspace$ ]]
  [ -f "$plain/summary.md" ]
  run bash "$SCRIPT" -n test-ns -w kiro-workspace --label demo
  [ "$status" -eq 0 ]
  labelled="$(find "$TEST_TMP/docs/evidence" -maxdepth 1 -type d -name '*-kiro-workspace-demo' | head -1)"
  [ -n "$labelled" ]
  cd - >/dev/null
}
