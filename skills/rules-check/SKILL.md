---
name: rules-check
description: Use when asked to audit, clean up or shorten your own CLAUDE.md, AGENTS.md, rules, skills, commands or agents; when an agent ignores a rule or follows an outdated one; or after a large edit to any of them. Finds duplicates, contradictions, stale facts, shouting, history and text loaded twice, then proposes edits and asks before applying them.
---

# Rules check

Rules files only grow, and the agent reads all of them every session. A duplicate drifts, a stale path sends the agent looking for something that is gone, and ten rules marked CRITICAL leave none that stand out. This is a periodic clean-up of the text you give your agent.

## 1. Measure

Run `kit rules-report` in the project (without the `kit` command: `bash <kit folder>/bin/kit-rules-report`). It is read-only and lists what loads in every session and its size, files with the same text that both load, paths that do not exist, and capital-letter shouting per file. It reports candidates, not verdicts.

## 2. Judge

Read the files that load every session first, because every session pays for them. Then read the skills, commands and agents you use.

| Check | Why |
|---|---|
| Each rule is written once. Other files point to it. | Two copies drift apart, and the agent follows whichever it read last. |
| No two files disagree. Pick the owner of the fact and fix the other file. | The agent cannot know which one you meant. |
| Facts are still true: paths, scripts, commands, versions, prices, limits, who does what. Check each against the machine or the official page, and put a "checked on" date on prices. | A wrong fact is followed as faithfully as a right one. |
| A rule is a plain sentence with its reason, instead of ALWAYS, CRITICAL or NON-NEGOTIABLE. | The reason lets the agent handle the case you did not foresee. When everything shouts, nothing stands out. |
| No history: when a rule was added, what it replaced, which incident caused it. Keep a past event only if it changes what to do. | It costs tokens and does not change behaviour. It belongs in git or a changelog. |
| The same text does not load twice, for example an `AGENTS.md` that is a copy of your user `CLAUDE.md`. Exclude one with `claudeMdExcludes` in `settings.json`, or keep one file and import it with `@AGENTS.md`. | You pay for it twice. |
| Detail that only some tasks need sits in a skill, a path-scoped rule or a linked file. | Always-loaded text should be what every task needs. |
| A reviewer or helper agent runs only where a mistake is expensive: money, sign-in, deletions, a public release. | Each agent costs tokens and time, and a second opinion on a typo finds nothing. |
| A skill's output instruction agrees with its next step, and a rule a script already enforces only names the script. | Contradictory steps make the result depend on luck. |

For a deeper pass in Claude Code, run `/doctor prompt-audit` (2.1.283 or later). It reads the same files and changes nothing until you ask it to.

## 3. Propose, then ask

Show one table: file and line, what is wrong, the new text, and what the agent will do differently. Put the edits that change behaviour first and pure wording last. Apply only what the user approves, because these files steer every later session.

- **Never loosen a safety rule.** A rule about secrets, money, deletion, production or permissions keeps its full strength and may keep its strong word. You may add the reason or remove a duplicate. If you are not sure whether a rule is a safety rule, treat it as one and ask.
- If two safety rules disagree, propose the stricter one and say so.
- If a stale path belongs to a safety rule, repair the path. Do not remove the rule.
- Keep the user's own wording where it already works.

## 4. Finish

Run `kit rules-report` again and give the size before and after. Search for every fact you changed in the other files too, because a corrected fact is usually written in more than one place. List what you could not check.
