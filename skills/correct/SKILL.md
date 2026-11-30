---
name: correct
description: Use when you are corrected, a mistake repeats, or a lesson is learned. Encode it in the strongest guard (architecture, types, detector, test, hook) before writing prose; keep a rule-to-guard map; propose retiring rules whose mistake is now impossible.
---
<!-- adapted from MIT-licensed skills in https://github.com/cursor/plugins (pstack, cursor-team-kit); see THIRD_PARTY_NOTICES.md -->

# Correct

A rule that lives only in a prose file (CLAUDE.md, a wiki, memory) is a preference, not a gate: nothing fails when an agent skips it. Assume every future agent sees only the files it opened, copies the nearest example, and takes the shortest path that compiles. Make the mistake impossible there.

## 1. Classify

Fix the instance first. Then name the **class**: a reported bug is a sample of a defect class. A class counts once it has happened twice; a first occurrence still gets a note and a proposed guard. Evidence: `git log`, reverts, review comments, the correction itself. Grep every sibling surface.

## 2. Climb the ladder: stop at the highest rung that works

| Rung | Guard | Example |
|---|---|---|
| 1 | Architecture: one owner per state, hidden internals, delete the old way | the code itself |
| 2 | Types: the bad state is unrepresentable | strict compiler flags, schema validation at the edge |
| 3 | Lint or detector whose **error names the fix** (the file, type or function to use instead) | an ESLint rule, a grep-based CI check |
| 4 | Test, proven by mutation (it fails when the code is broken) | the project's test suite |
| 5 | Hook that blocks the tool call | a Claude Code PreToolUse hook (see this kit's `hooks/`) |
| 6 | Doc or note, only for judgment calls | CONTRIBUTING, an ADR |

Say in the reply why each higher rung did not work. If the pattern is already widespread, fail only on *added* occurrences.

## 3. Build the guard, then prove it

- **Prove it fails on the real past mistake** (the commit that made it) and passes on the fix. A check never seen failing is a dead gate.
- A hook is not installed until it is registered in `settings.json`; check that it fires.
- Exceptions live on the offending line: reason, expiry, and who approved.

## 4. Keep the map

Keep one table in the repo (for example `docs/rules.md`): rule, rung, guard file, proof. A rule with an empty guard cell is a repeat waiting to happen: fix it at a higher rung in the same change.

## 5. Retire, never silently

When a rule's guard exists and the mistake can no longer happen, **propose** removing the prose: list the line, the guard and the proof. The human approves; you do not delete. Mark the map row `retire-proposed <date>`.

Reply with: class and evidence, rung chosen and why not higher, guard file, failing-then-passing proof, map row, retire proposals.
