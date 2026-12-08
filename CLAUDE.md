# CLAUDE.md

Project status, goals, conventions and the backlog live in AGENTS.md (shared with opencode workers
and other agents). Update the Status and Backlog sections there, not here.

@AGENTS.md

## Claude Code specifics

- History: the original session's transcript is gone. Its record is the claude-mem observations
  for project `kiro-to-devworkspaces` (2026-10-16, sessions S370–S388; e.g. obs 2617–2635, 2702–2706).
  Search with the mem-search skill before re-investigating anything. On 2026-12-07 we asked all
  other running Claude sessions; none had history on this repo, so don't repeat that.
- Red Hat docs: use the OKP MCP tools (`redhat-product` skill). The Dev Spaces 3.29+ docs are
  split into per-topic pages (`whats_new-ref_technology_preview`, `whats_new-ref_known_issues`,
  `develop-con_ides_in_workspaces`). Re-check them for each new Dev Spaces release and record any
  change in Kiro's support status in AGENTS.md and `docs/findings.md`.
- Cluster access: an `oc login` session or `KUBECONFIG=./kubeconfig`. Test clusters are short-lived
  RHDP sandboxes. Confirm the cluster is reachable before running scripts, and don't trust the
  checked-in kubeconfig to be live.
- Phase 3 needs a human at the Kiro desktop (browser OAuth and Builder ID sign-in). Prepare the
  cluster and workspace, then hand Dan exact steps. Don't try to fake the OAuth handshake with curl.
- Good delegation candidates for the hosted model: shellcheck and yamllint fixes, README and findings
  edits, summarizing `/tmp/sshd.log` or must-gather output (`maas-ask -f`).
