---
name: session-mining
description: Use when asked what past Claude Code sessions reveal, "what can you learn from my last N sessions", to find automation opportunities from usage history, or to review why a continuous-learning store looks empty or stale.
---

# Session Mining

## Overview
Mine the Claude Code transcripts in `~/.claude/projects/**/*.jsonl` for recurring requests, corrections, rituals and broken automation, then turn the strongest patterns into skills, script fixes and notes. The request recurs; this is the repeatable recipe.

## Health check FIRST (cheap, always)
If you run a passive learning loop (see [instinct-loop.md](instinct-loop.md)), verify it before mining by hand:
- Is the store non-empty? An empty store means the loop is broken upstream.
- Does the extraction log show crashes? Reproduce a failure before blaming a runtime version.
- Do the raw traces have blank fields? That points at a wrong path in the logging hook.
Fix the loop before or alongside manual mining; otherwise the same request recurs forever.

## Extraction recipe (token-cheap, mechanical, before any LLM pass)
1. List sessions: `ls -t ~/.claude/projects/*/*.jsonl | head -N`. The most recent files are often headless runs (auto-fix, review bots), not human sessions; the human sessions are the multi-megabyte files.
2. Per session, extract ONLY the user text to a scratch directory (skip tool results and system reminders):
   `jq -r 'select(.type=="user") | .message.content | if type=="string" then . elif type=="array" then ([.[]|select(.type=="text")|.text]|join("\n")) else empty end' <file>`
3. Cheap aggregates across all N: slash-command usage (grep `<command-name>`), the first two words of every Bash tool call, and Agent dispatch descriptions.

## Analysis (fan out to a mid-tier model)
Split the extracted files across 3 to 4 subagents. Each reports: recurring request types (counts and quotes), corrections and frustrations (verbatim), repeated multi-step rituals, weaknesses in headless templates (dedup gaps, blank payloads, truncation), and candidate skills, with an explicit DO-NOT-PROPOSE list of automation that already exists.

## Turning findings into artifacts
- A repeated manual ritual becomes a skill; the mined sessions are the failing baseline, so cite them in the skill.
- A defect in a headless template gets a script patch (dedup hash gates, empty-payload guards, do not consume input on failure).
- A one-off lesson becomes a note in the project's memory or docs.
- Every fix gets a blast-radius sweep: other scripts sharing the same broken path or pattern.

## Red flags
- Proposing a skill that duplicates an existing workflow or agent: check the existing list first.
- Reading raw multi-megabyte JSONL into context: always extract the user side first.
- Reporting findings without fixing the broken learning loop: the loop is the point.
- Transcripts can contain secrets and personal data; keep extracts in a scratch directory and never paste them into a public place.
