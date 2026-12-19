# How the memory works

`kit memory` is a small, plain-markdown memory for lessons. The kit stores the files locally and does not send them itself. When you inject the index, open a lesson in a model-backed session, or call the optional Claude-powered lesson helper, the configured provider can receive that content.

```
~/.claude/memory/            (KIT_MEMORY_DIR)
  MEMORY.md                  the root index: ONE short line per lesson, optionally loaded at session start
  MEMORY-<theme>.md          optional sub-indexes, linked from the root, read on demand
  <slug>.md                  one lesson: frontmatter (name, description, type) + body
```

## The loop

1. **Session start.** With `KIT_MEMORY_INJECT=1`, the `memory-index` SessionStart hook injects only the root `MEMORY.md` (cut at ~24 KB). Lessons are not loaded; the agent opens one when its one-line hook is relevant.
2. **Before work.** `kit memory recall <topic>` searches the index and every lesson (fixed string, case-insensitive).
3. **After a lesson.** `kit memory add <slug> --title ... --hook "one line"` writes the file and appends one index line. If the theme already has a file, edit it: one file per THEME, never a dated micro-file.
4. **Keep it healthy.** `kit memory lint` reports unindexed files, dangling index lines, near-duplicates (`kit check-originality`), an oversized root index (warning from ~17 KB: split a theme into `MEMORY-<theme>.md`, an error from ~24 KB, which is more than a session can read), overlong index lines and lessons without frontmatter. `--strict` fails on warnings too.
5. **From lesson to gate.** A lesson in a file is a preference, not a gate. `kit encode-lesson <lesson.md>` asks `claude -p` to draft a candidate regex check and writes it to `./check-candidates/` for a human to review; `kit encode-lesson --try <candidate> <dir>` shows what it would flag. A candidate is never active and never applied.

`kit memory init` creates the folder, the index and three neutral example lessons. `kit memory snippet` prints a block for your `CLAUDE.md` that tells an agent how to use all this.

Why the index is the only thing loaded: every line costs attention in every session. Short lines, one per lesson, and a split into themes when the file grows, keep that cost flat while the knowledge grows. The agent is told to verify a memory claim (a file, a command, a flag) before relying on it, because an entry describes the past.

Agents may write `~/.claude/memory` (only `~/.claude/kit/` and the settings files are protected by `protect-config`).

Automatic index injection is **off by default**, including after `kit memory init`. Edit your own `kit.conf` and set `KIT_MEMORY_INJECT=1` to opt in. Do not put secrets or confidential information in an index you share with Claude.
