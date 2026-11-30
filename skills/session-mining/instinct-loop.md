# Instinct loop (continuous learning)

A passive loop that feeds the health check in SKILL.md. The store is a FEED, not truth: nothing auto-writes rules; a human confirms. Implement it with whatever scripts you like; this is the shape that has worked.

1. **Capture**: a PostToolUse hook appends `time / cwd / tool / detail` to a per-session trace file (for example `~/.claude/instincts/traces/<session>.trace`). No LLM, never blocks.
2. **Distill**: a daily job runs ONE small-model pass over the day's traces and emits 0 to 4 instincts `{trigger, action, confidence 0.3-0.9, scope}`. Require a minimum number of trace lines so quiet days cost nothing.
3. **Merge**: dedupe by normalised trigger plus action; repeats bump `count` and confidence; a project-scoped instinct seen in 2 or more contexts is promoted to global.
4. **Surface**: confidence of at least 0.8 AND count of at least 2 lands in a `candidates.md` review queue.
5. **Confirm**: a human folds real candidates into the project's rules or notes and records the rejected ones so they do not resurface.

Guardrails: at most one small-model call per day; project scoping stops cross-project leakage (React patterns must not leak into a Python repo); the loop complements, not replaces, writing the lesson down at the moment it is learned.
