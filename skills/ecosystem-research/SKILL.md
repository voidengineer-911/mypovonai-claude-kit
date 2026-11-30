---
name: ecosystem-research
description: Mine public GitHub issues, Hacker News and Stack Overflow for real production failures, architecture regrets and performance cliffs in a technical domain BEFORE writing the first line of code. Outputs a PITFALLS-EXTERNAL.md with verified issue URLs and concrete mitigations, and caches it so the same domain is not re-mined. Use for "research the ecosystem for X", "what production failures exist in X", "before I start building X, what should I know".
---

# Ecosystem Research

Mine the public web for production failures in a domain BEFORE writing code. Output a structured `PITFALLS-EXTERNAL.md` whose every claim carries a live issue URL and a concrete mitigation, and cache it so the research is not repeated.

## Invocation

| Form | Meaning |
|---|---|
| `/ecosystem-research <domain>` | Fresh research (or surface the cache if under 90 days old) |
| `/ecosystem-research <domain> --refresh` | Re-mine even if the cache is fresh |
| `/ecosystem-research <domain> --mechanical` | Cheap path: a small fast model does the mining and summarising, one stronger-model call does the synthesis |
| `/ecosystem-research list` | Show researched domains and their ages |

## What "domain" means

A focused technical scope you would want lessons for: `express + bullmq + redis on a PaaS`, `nextjs app router on serverless`, `payment gateway X integration`, `whatsapp cloud api webhook handling`, `prisma + serverless postgres migrations`, `expo react native + supabase auth`.

Too broad (`saas`, `web development`): ask the user to narrow it. Too narrow (`some-lib v5.0.1`): read that library's issues directly instead.

## Cost discipline

Decide the mode from the trigger and say what it will cost before dispatching. Manual quality run: roughly 150k tokens of a mid-tier model. Refresh of a fresh cache: roughly half. Mechanical: about a tenth, at lower quality. If the user may have wanted the cheap path, ask first; the cost choice is the highest-blast-radius decision in this skill.

## Workflow

1. **Parse and cache-check.** Slugify the domain (lowercase, kebab-case). Cache location is a project decision (for example `docs/research/<slug>.md` or your memory directory). If a cache under 90 days old exists and there is no `--refresh`, summarise it and ask: use as is, refresh, or show the full list.
2. **Dispatch ONE research subagent** with the prompt in `references/research-prompt.md` (fill in `<DOMAIN>`). It scans about 20 repos shallowly and the top 8 deeply, plus HN and Stack Overflow, and returns JSON.
3. **Validate every pitfall** before keeping it:
   - `issue_url` must be a live `https://github.com/<owner>/<repo>/issues/<n>`; check with `gh api repos/<owner>/<repo>/issues/<n> --jq .state`. A 404 or empty answer drops the pitfall (hallucinated citations are the failure mode this guards against).
   - A "recurring" claim needs 3 or more independent reports (one forum post is a bias amplifier, not a pitfall).
   - The mitigation must be concrete: a file, a config, a pattern, a library. "Be careful" is dropped.
   Tell the user how many were dropped.
4. **Write `PITFALLS-EXTERNAL.md`** (project `docs/`): domain, date, sources scanned, 8 to 12 pitfalls (what, where, why, mitigation, mitigation file path), and the top patterns that missed the 3-report bar, marked informational.
5. **Report** in a few lines: domain, mode, sources scanned, pitfalls kept and dropped, output path, cache age. Do not paste the table into chat.

## Anti-patterns

| Pattern | Why it is avoided |
|---|---|
| A pitfall from a single forum post | Bias amplification |
| Storing findings without verifying URLs | Citation rot |
| Re-mining every session | Token blowout; that is what the cache is for |
| No target file for the mitigation | Findings without a destination are never applied |
| Auto-applying pitfalls to in-flight code | Out of scope: the output is input to a human and to the plan doc |

## Recovery

| If | Do |
|---|---|
| The subagent times out or errors | Retry once; then drop to mechanical mode |
| `gh api` is rate limited | Wait 60 s and retry; if it persists, skip URL verification for that batch and flag it |
| Zero repos found | Say the domain may be too narrow, too new or closed source; do not fake findings |
| Issue mining fails for all repos | Likely auth: ask the user to run `gh auth status` |

## Does not

Modify project code, write the plan doc, push anything, or crawl sites that need auth. It feeds a plan; it does not replace one.
