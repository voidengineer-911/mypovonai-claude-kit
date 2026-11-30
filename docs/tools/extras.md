# Extras

## kit skill-comply

Measures whether a rule is OBEYED: for each rule it builds a throwaway fixture, runs `claude -p` on a scenario where the rule should fire, and checks a regex against the tool-call trace. On demand (one model run per rule); the run uses `--permission-mode plan`, so the agent cannot edit or execute anything. `kit skill-comply all`, `--list`, `--rules FILE` for your own manifest (`lib/comply-rules.json` shows the shape). No `claude`, or every run failing, prints NOT RUN and exits 3: never a pass.

## kit restore-drill

Runs `KIT_RESTORE_DRILL_CMD` (it must restore a backup somewhere harmless, verify it, print `PASS`, exit 0). PASS needs all three: exit 0, the word PASS, no FAIL. Results go to `$KIT_STATE_DIR/restore-drill.log`; a FAIL alerts through `KIT_NOTIFY_CMD`. **Not configured is exit 3**, loudly. `--status [--max-age-days 14]` exits 1 when the last PASS is stale or there never was one.

## kit statusline

A one-line statusLine for Claude Code: project, branch (dirty, ahead, behind), model, context % (marked `~` when estimated from the transcript size), session cost, and a HANDOFF nudge from 60% context. Wire it yourself:

```json
"statusLine": { "type": "command", "command": "kit statusline" }
```

`--plain` or `NO_COLOR` turns colour off.

## kit check-originality

`kit check-originality --dir D [--fail-at 40] [--exclude GLOB]... [--entity NAME]...`: Jaccard overlap of 8-word shingles between markdown files; `--entity` blanks product/client names first so a find-and-replace re-skin still scores as a duplicate. Comparing nothing is exit 2.

## kit encode-lesson

See [../memory.md](../memory.md). Review-only; no `claude` is exit 0 with guidance, a failed call writes nothing and exits 3.

## ghas-guard (not shipped)

The source this was ported from also had a guard for a per-organisation GitHub Advanced Security billing setting. It polices one org's policy and has no neutral form, so it is not part of the kit.
