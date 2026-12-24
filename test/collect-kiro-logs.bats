#!/usr/bin/env bats
#
# Offline tests for scripts/collect-kiro-logs.sh. Builds a fake Kiro logs tree in a temp dir;
# the "tokens" below are synthetic strings, not real credentials.
#
# Run with: bats test/collect-kiro-logs.bats

SCRIPT="$BATS_TEST_DIRNAME/../scripts/collect-kiro-logs.sh"

setup() {
  TEST_TMP="$(mktemp -d)"
  ROOT="$TEST_TMP/logs"
  OLD="$ROOT/20260101T000000"
  NEW="$ROOT/20260102T000000"
  mkdir -p "$OLD/window1/exthost" "$NEW/window1/exthost/output_logging_1" "$NEW/window2/exthost"
  echo "old session" > "$OLD/main.log"
  JWT="eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiJ0ZXN0dXNlciJ9.c2lnbmF0dXJlLXRlc3Q"
  cat > "$NEW/window1/exthost/output_logging_1/1-Red Hat OpenShift Dev Spaces.log" <<EOF
GET https://api.lab.example.internal:6443/apis Authorization: Bearer $JWT
callback http://127.0.0.1:4242/callback?code=abc123&state=deadbeef
{"accessToken":"sha256~abcdefghijklmnop","username":"u1"}
token sha256~zyxwvutsrqponmlk
EOF
  echo "connector 0.11.1 channel" > "$NEW/window2/exthost/1-Dev Spaces Connector.log"
  echo "exthost window2 api.lab.example.internal" > "$NEW/window2/exthost/exthost.log"
  echo "unrelated" > "$NEW/window1/exthost/other.log"
  printf 'api.lab.example.internal=api.cluster.example.com\n' > "$TEST_TMP/hosts.local"
}

teardown() { rm -rf "$TEST_TMP"; }

@test "--help exits 0" {
  run bash "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"--host-map"* ]]
}

@test "picks the newest session, copies matching logs only, writes a manifest" {
  run bash "$SCRIPT" -o "$TEST_TMP/out" --logs-root "$ROOT"
  [ "$status" -eq 0 ]
  [ -f "$TEST_TMP/out/window1_exthost_output_logging_1_1-Red_Hat_OpenShift_Dev_Spaces.log" ]
  [ -f "$TEST_TMP/out/window2_exthost_exthost.log" ]
  [ ! -e "$TEST_TMP/out/window1_exthost_other.log" ]
  ! grep -rq "old session" "$TEST_TMP/out"
  [ -f "$TEST_TMP/out/window2_exthost_1-Dev_Spaces_Connector.log" ]
  [ "$(wc -l < "$TEST_TMP/out/MANIFEST.txt")" -eq 3 ]
}

@test "redacts JWTs, sha256 tokens, bearer values and OAuth query values" {
  run bash "$SCRIPT" -o "$TEST_TMP/out" --logs-root "$ROOT"
  [ "$status" -eq 0 ]
  f="$TEST_TMP/out/window1_exthost_output_logging_1_1-Red_Hat_OpenShift_Dev_Spaces.log"
  ! grep -q 'eyJ' "$f"
  ! grep -q 'sha256~[a-z]' "$f"
  ! grep -q 'abc123' "$f"
  ! grep -q 'deadbeef' "$f"
  grep -q 'Bearer <redacted>' "$f"
  grep -q '"accessToken":"<redacted>' "$f"
  grep -q '"username":"u1"' "$f"
}

@test "host map replaces real hostnames" {
  run bash "$SCRIPT" -o "$TEST_TMP/out" --logs-root "$ROOT" --host-map "$TEST_TMP/hosts.local"
  [ "$status" -eq 0 ]
  ! grep -rq 'lab.example.internal' "$TEST_TMP/out"/*.log
  grep -q 'api.cluster.example.com' "$TEST_TMP/out/window2_exthost_exthost.log"
}

@test "refuses a non-empty output directory" {
  mkdir -p "$TEST_TMP/out"; touch "$TEST_TMP/out/x"
  run bash "$SCRIPT" -o "$TEST_TMP/out" --logs-root "$ROOT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not empty"* ]]
}
