# Changelog

## Unreleased

- docs: team way (roles, failing-first, review stamps on the exact head, hook block = stop), batched merge queue + quick PR lane with a template workflow, verification lessons, public repo checklist, a CLAUDE.md snippet for agents
- ai-review: the documented caller no longer reviews on every push; the `re-review` label asks for another review, and a changed base branch starts one. **Copy the new caller and require all three checks.** Its `if:` replaces the filters inside the called workflow: a job skipped there counted as a passed required check, so a draft or an unrelated label could pass an unreviewed head. Works in a merge queue; runs on `ubuntu-24.04`
- new skill `rules-check` and command `kit rules-report`: audit your own CLAUDE.md, skills, commands and agents (duplicates, contradictions, stale facts, shouting, history, text loaded twice)
- skills corrected: Neon `suspend_timeout_seconds` `0` is the plan default (300 s) and `-1` is never suspend; `neon-audit` uses the current Launch price with no included hours (it assumed 300) and reports a compute whose scale to zero is off; `railway-ops` says where the CLI login token really is
- skills: `agent-self-evaluation` gains a "test fails without the change" gate; `babysit-prs` gains queue-safety rules

## v0.2.0 (unreleased source)

- dispatcher: `kit <name>` runs `bin/kit-<name>`; `kit help` lists every pack command
- merge and CI safety: `kit merge-gate` (zero checks is never green, head pinned to the reviewed sha), `kit pin-actions` (`--check` / `--fix`), `kit dead-gate-detect`, `kit host-lock`
- PR flow: `kit changelog-assemble`, `kit relabel-after-review`, `kit safe-to-admin-merge`, `kit gate-guard`, `kit merge-train`, `kit drain` (all gh-based, `DRY_RUN` supported)
- PR quality CI: reusable workflows `ai-review.yml` (your own API key, fail-closed, fork-safe) and `pr-quality.yml` (PR body sections, slop baseline, capability ratchet) with their scripts under `ci/`
- supply chain: `kit fleet-dep-audit` (npm, pnpm, yarn, bun; OSV fix paths), `kit scan-lockfile`, `kit check-provenance` with a `VENDOR-PROVENANCE.md` template
- session continuity: `kit handoff` (per-session handoff files, SessionStart menu, PreCompact reminder), `kit loop-watchdog` (restart cap per hour, progress check, stop file), `kit hung-job-guard`
- memory: `kit memory` (`init`, `add`, `recall`, `lint`), an opt-in SessionStart hook for the index, `kit encode-lesson` (review-only candidate checks), `kit check-originality`
- extras: `kit skill-comply`, `kit restore-drill` (missing config is exit 3, never a pass), `kit statusline`
- Windows: native support through Git Bash (python3 shim, copied skills, Dev Drive / ReFS note), a `windows-latest` CI job, LF line endings
- security: sed/awk/grep programs are never built from paths or names; fork review approval is tied to the exact commit SHA, not a PR label
- hooks: 3 new SessionStart / PreCompact hooks (`handoff-session-start`, `handoff-precompact`, `memory-index`); none of them blocks

## v0.1.0

- first release: 8 PreToolUse guards, 2 PostToolUse helpers, one worktree per task with cloned dependencies, safe cleanup, `kit doctor` / `kit stats`, 14 skills
