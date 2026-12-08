#!/usr/bin/env bats
#
# Offline tests for editor_devfile_to_template in scripts/lib.sh -- the
# DevWorkspaceTemplate transform that scripts/provision.sh section 1 uses to
# materialise the Kiro editor. It must inject CHE_DASHBOARD_URL (and
# CLUSTER_CONSOLE_URL when known) into every container component, or the
# editor's kiro:// handoff link carries url=undefined and
# redhat.devspaces-remote-ssh aborts before `oc login`
# (docs/research/kiro-uri-url-undefined.md).
#
# No cluster and no `oc` needed: the fixture in
# test/fixtures/editor-kiro.devfile.yaml stands in for the real editor
# definition from the editors-definitions ConfigMap.

LIB="$BATS_TEST_DIRNAME/../scripts/lib.sh"
FIXTURE="$BATS_TEST_DIRNAME/fixtures/editor-kiro.devfile.yaml"

# Render the fixture through lib.sh in a subshell so lib.sh's `set -e` and
# die() stay contained in the subshell. Input: YAML on stdin.
render() { # <template-name> <dashboard-url> [console-url]
  ( source "$LIB"; editor_devfile_to_template "$@" ) < "$FIXTURE"
}

# The fixture as JSON, for comparing output components against the input.
fixture_json() {
  ( source "$LIB"; yaml2json ) < "$FIXTURE"
}

env_of() { # <component-name> <output-json>  -> that component's .container.env
  jq -c --arg c "$1" '.spec.components[] | select(.name==$c) | .container.env' <<<"$2"
}

@test "output is a valid DevWorkspaceTemplate envelope" {
  run render kiro-workspace-kiro-editor https://devspaces.example.com
  [ "$status" -eq 0 ]
  [ "$(jq -r '.kind' <<<"$output")" = "DevWorkspaceTemplate" ]
  [ "$(jq -r '.apiVersion' <<<"$output")" = "workspace.devfile.io/v1alpha2" ]
  [ "$(jq -r '.metadata.name' <<<"$output")" = "kiro-workspace-kiro-editor" ]
}

@test "both container components get CHE_DASHBOARD_URL exactly once, with the given value" {
  run render tmpl https://devspaces.example.com
  [ "$status" -eq 0 ]
  for comp in che-code-sshd-kiro che-code-sshd-kiro-page; do
    env="$(env_of "$comp" "$output")"
    [ "$(jq '[.[] | select(.name=="CHE_DASHBOARD_URL")] | length' <<<"$env")" -eq 1 ]
    [ "$(jq -r '.[] | select(.name=="CHE_DASHBOARD_URL") | .value' <<<"$env")" \
        = "https://devspaces.example.com" ]
  done
}

@test "CLUSTER_CONSOLE_URL is injected when a console URL is passed" {
  run render tmpl https://devspaces.example.com https://console.example.com
  [ "$status" -eq 0 ]
  for comp in che-code-sshd-kiro che-code-sshd-kiro-page; do
    env="$(env_of "$comp" "$output")"
    [ "$(jq -r '.[] | select(.name=="CLUSTER_CONSOLE_URL") | .value' <<<"$env")" \
        = "https://console.example.com" ]
  done
}

@test "CLUSTER_CONSOLE_URL is absent when no console URL is passed" {
  run render tmpl https://devspaces.example.com
  [ "$status" -eq 0 ]
  [ "$(jq '[.spec.components[].container.env[]? | select(.name=="CLUSTER_CONSOLE_URL")] | length' <<<"$output")" \
      -eq 0 ]
}

@test "an empty-string console URL is treated as unset" {
  # provision.sh passes "" when the console URL cannot be determined.
  run render tmpl https://devspaces.example.com ""
  [ "$status" -eq 0 ]
  [ "$(jq '[.spec.components[].container.env[]? | select(.name=="CLUSTER_CONSOLE_URL")] | length' <<<"$output")" \
      -eq 0 ]
}

@test "a pre-existing CHE_DASHBOARD_URL with a wrong value is replaced, not duplicated" {
  # The fixture ships a stale CHE_DASHBOARD_URL on che-code-sshd-kiro.
  run render tmpl https://devspaces.example.com
  [ "$status" -eq 0 ]
  ! grep -q 'wrong-legacy-value.example.com' <<<"$output"
  [ "$(jq '[.spec.components[].container.env[]? | select(.name=="CHE_DASHBOARD_URL")] | length' <<<"$output")" \
      -eq 2 ]
}

@test "pre-existing unrelated env entries are preserved" {
  run render tmpl https://devspaces.example.com https://console.example.com
  [ "$status" -eq 0 ]
  env="$(env_of che-code-sshd-kiro "$output")"
  [ "$(jq -r '.[] | select(.name=="CODE_CLIENT_IMAGE") | .value' <<<"$env")" \
      = "registry.redhat.io/devspaces/code-rhel9:latest" ]
}

@test "the volume component is unchanged" {
  run render tmpl https://devspaces.example.com https://console.example.com
  [ "$status" -eq 0 ]
  in_vol="$(fixture_json | jq -S '.components[] | select(.name=="kiro-state")')"
  out_vol="$(jq -S '.spec.components[] | select(.name=="kiro-state")' <<<"$output")"
  [ "$in_vol" = "$out_vol" ]
}

@test "commands and events pass through into the template" {
  run render tmpl https://devspaces.example.com
  [ "$status" -eq 0 ]
  [ "$(jq -r '.spec.events.postStart[0]' <<<"$output")" = "init-sshd" ]
  [ "$(jq -r '.spec.commands[0].id' <<<"$output")" = "init-sshd" ]
}

@test "only container components carry env; component count is preserved" {
  run render tmpl https://devspaces.example.com https://console.example.com
  [ "$status" -eq 0 ]
  [ "$(jq '.spec.components | length' <<<"$output")" -eq 3 ]
  [ "$(jq '[.spec.components[] | select(has("container") and (.container.env | length) > 0)] | length' <<<"$output")" \
      -eq 2 ]
}
