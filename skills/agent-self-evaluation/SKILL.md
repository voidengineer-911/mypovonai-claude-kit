---
name: agent-self-evaluation
description: Use after any non-trivial task (3+ files, multi-step workflow, migration, design doc, 3+ attempt debug) and before claiming "done". Runs a gate checklist; every gate ends `done(evidence)` or `skip: <reason>`. Catches omissions, overconfidence and skipped gates (like the blast-radius sweep) before the user has to.
metadata:
  type: workflow
---

# Agent Self-Evaluation

A deliberate gate before a "done" / "ready" / "merged" claim. It catches what confidence hides: the check you meant to run and did not.

## When to activate
- After code spanning **3+ files or 50+ lines**
- After a **multi-step workflow** (implement, test, review; migration; rename; host or ID rotation)
- After a **3+ attempt** debugging session
- After a **design doc, architecture decision or written analysis**
- Before any **"done" / "ready" / "pushed" / "merged" / task-complete** claim
- When the user asks "how good was that?" (answer with the gate results, not a score)

## The gate
Every item ends in exactly one of `done(<evidence>)` or `skip: <reason>`. A silent skip, or an item with neither, means not done. Evidence is a command output, a count, a path or a URL, never "looks fine".

- [ ] **Blast radius swept**: grepped EVERY reference to the changed identifiers (new fields, enum values, routes, hosts, IDs, env keys, renamed symbols) across code, config, CI workflows, cron, monitors, docs, `.env.example` and sibling repos. **State the result** ("swept X -> clean" or "found + fixed N"). Do NOT `grep | head` a sweep: truncation is how the one host that mattered gets missed.
- [ ] **Whole defect class fixed**: found and fixed every sibling of the reported bug, not just the named surface.
- [ ] **Every datum has a surface**: any new field or table with business meaning has a view or edit path.
- [ ] **Docs parity**: docs updated in the SAME change.
- [ ] **Tests and verification actually ran**: pass/fail with output, not assumed. Claims checked against actual state (runtime, database, CI), not defaults.
- [ ] **Test fails without the change**: the new or changed test was seen RED against the old code (or with the fix reverted), and the changed test files appear in the runner's report as run, not skipped. "No test files found" is not a pass.
- [ ] **Security and scaling gates**: the project's own security and performance rules that apply to this change were checked.

## Output
```
Gates: blast-radius <result> · class <result> · docs <state> · tests <state> · ui <state> · sec <state>
Not verified: <what you could not check, and why>
```
Any gate without `done(evidence)` or `skip: <reason>`: fix it before claiming done. Then state next steps, risks and rollback in one line each, if they exist.

## Wiring (optional)
This skill is the manual, thorough version. For a nudge, a Stop hook can print the same checklist as a reminder at the end of multi-file sessions.
