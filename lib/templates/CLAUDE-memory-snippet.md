## Memory (kit memory)

- Memory lives in `~/.claude/memory/`: `MEMORY.md` is the index (one short line per lesson); each lesson is its own file with `name` / `description` frontmatter.
- Before work in an area, `kit memory recall <topic>`; if a lesson exists, read it. At session start the index is already in context: open a lesson only when it is relevant.
- A new lesson goes in with `kit memory add <slug> --title ... --hook "one line"`. One file per THEME: if the theme exists, edit that file instead of adding a near-duplicate.
- Keep `MEMORY.md` under ~17 KB. When it grows, move a theme into `MEMORY-<theme>.md` and link it from the root. Run `kit memory lint` after changing memory: it must report 0 errors (no unindexed file, no dangling index line, no duplicate).
- A lesson that should be a gate (a check that fails, a hook, a test) is encoded as one: `kit encode-lesson <lesson.md>` drafts a candidate check for a human to review. A lesson file alone is a preference, not a gate.
- Verify before asserting: a memory entry is a claim about the past. If it names a file, command or flag, check it still exists before relying on it.
