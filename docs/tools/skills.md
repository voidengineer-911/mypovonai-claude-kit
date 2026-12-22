# Skills

Fifteen Claude Code skills, linked into `~/.claude/skills/` by `install.sh`. A skill is a prompt Claude loads when its description matches the task; these encode a method, not a tool.

| Skill | Use it when | What it checks |
|---|---|---|
| `agent-self-evaluation` | before claiming "done" on anything non-trivial | a gate checklist where every item ends `done(evidence)` or `skip: <reason>`: blast radius swept, whole defect class fixed, docs parity, tests actually ran |
| `blast-radius` | before calling a change done; "what could this break" | inventory every touched identifier, sweep all scopes in one pass, name the one fact that makes it safe, prove it up a five-step ladder, report what each clearance rests on. Pairs with [`blast-radius.sh`](blast-radius.md) |
| `benchmark-vet` | before quoting a measured number (p95, speedup, cost) | nine questions (errors next to latency, did the work happen, warmup, sample size, baseline, why not double...) and a verdict: VERIFIED, NOT VERIFIED or INCONCLUSIVE |
| `babysit-prs` | "merge the open PRs", "watch CI until green" | one standing loop to merged-or-blocked that survives Monitor timeouts and never merges around a failing check |
| `correct` | you were corrected, or a mistake repeats | encode the lesson in the strongest guard (architecture, types, lint, test, hook) before prose, prove the guard fails on the real past mistake, keep a rule-to-guard map, propose retiring rules that became impossible to break |
| `rules-check` | your CLAUDE.md, skills, commands or agents have grown, contradict each other or are ignored | each rule once, no contradictions, facts still true, plain sentences with a reason, no history, nothing loaded twice; proposes edits and asks, never loosens a safety rule. Starts from [`kit rules-report`](extras.md) |
| `audit-from-source` | you are handed an article, video or post about failure modes and asked to audit a repo against it | the whole chain without re-prompting: ingest, derive a lens, audit, keep the lens, fix, PR to merged, post-merge sweep |
| `ecosystem-research` | before building in an unfamiliar domain | mine GitHub issues, HN and Stack Overflow for real production failures; every pitfall needs a live issue URL, 3 or more independent reports and a concrete mitigation |
| `session-mining` | "what do my past sessions reveal?" | extract user-side text from transcripts mechanically, fan out analysis, turn repeated rituals into skills; includes the passive "instinct loop" design |
| `neon-audit` (+ `scripts/neon-audit.py`) | a Neon Postgres bill is high | CU-h = active hours x average CU; read-only auditor plus the rules for pinners (polls, health checks, short cache TTLs) and the CU floor |
| `neon-postgres-ops` | touching a Neon connection string, test resets, Serializable transactions, backups | pre-flight checklist of production traps (pooling, destructive-reset guard, P2034 retry, pool starvation, tested restores) |
| `railway-ops` | deploying to or debugging Railway | pre-flight checklist (variable deletion via API, `watchPatterns`, redeploy from source, stuck gates, warn-and-continue migrations) |
| `cloudflare-workers-ops` | deploying or debugging anything on Cloudflare Workers | traps as symptom, cause, fix, verify: dashboard variables wiped by a deploy, secrets read at module scope, Prisma engine on Workers, tests that prove the wrong runtime, `/health` that proves only the code version, cron weekday rules, Durable Object alarm races, Workers AI reasoning budgets |
| `vercel-ops` | deploying or debugging on Vercel | traps: environment scoping, deploy quota, aliases and Server Action origin checks, stale error output, verifying production after a deploy |
| `arabic-rtl-ui` | building or reviewing right-to-left or Arabic UI | traps: letter-spacing that breaks joined scripts, clipped gradient text, digit conversion, bidi and mirrored layout, locale formatting; generalises to other RTL scripts |

`blast-radius`, `benchmark-vet` and `correct` are adapted from the MIT-licensed [cursor/plugins](https://github.com/cursor/plugins) skills of the same intent; each file carries the attribution.

Every skill is model-invocable: Claude loads it when its description matches the task. `neon-postgres-ops` and `railway-ops` are read-only checklists whose descriptions ask to be loaded BEFORE writing the code or running the command, so they must not be manual-only (until 0.2.0 they set `disable-model-invocation: true`, which meant Claude could never load them at the moment they matter).

`install.sh` skips a skill when `~/.claude/skills/<name>` already exists and is not the kit's own link, so it never replaces your skills.
