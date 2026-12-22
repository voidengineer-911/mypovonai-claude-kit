#!/usr/bin/env bash
# kit rules-report: the four lists, the ways a normal setup must stay quiet, and "a report is never a gate".
# shellcheck disable=SC2088  # the report prints a literal ~
. "$(dirname "$0")/lib.sh"
RR="$ROOT/bin/kit-rules-report"; C="$HOME/.claude"; P="$HOME/work/app"
rr() { bash "$RR" --dir "$P" --claude-dir "$C" 2>&1; }
part() { printf '%s\n' "$out" | awk -v h="$1" 'index($0, h) == 1 {on = 1; next} /^$/ {on = 0} on'; }
lacks() { case "$1" in *"$2"*) bad "$3 (found '$2')" ;; *) ok "$3" ;; esac; }
mkdir -p "$C/skills/demo/scripts" "$C/commands" "$C/rules" "$P/.claude/rules" "$P/docs"; git -C "$P" init -q
RULES='Work in small steps, because a small change is easy to undo.'

echo "loaded and twice"
printf '%s\n' "$RULES" > "$C/CLAUDE.md"; printf '%s\n\n' "$RULES" > "$HOME/AGENTS.md"
out="$(rr)"
assert_contains "$(part 'the same text')" "~/.claude/CLAUDE.md  =  ~/AGENTS.md" "a copy of the user rules in ~/AGENTS.md is loaded twice"
printf '{"claudeMdExcludes":["**/AGENTS.md"]}' > "$C/settings.json"; out="$(rr)"
assert_contains "$(part 'the same text')" "none" "claudeMdExcludes clears it"; lacks "$(part loaded)" "AGENTS.md" "and it is no longer counted"
printf '{}' > "$C/settings.json"; printf 'See @docs/more.md and `@docs/example.md`.\n' > "$P/CLAUDE.md"
printf 'more\n' > "$P/docs/more.md"; printf 'x\n' > "$P/docs/example.md"
printf 'always on\n' > "$P/.claude/rules/a.md"; printf -- '---\npaths: ["src/**"]\n---\nscoped\n' > "$P/.claude/rules/b.md"
out="$(rr)"; l="$(part loaded)"
lacks "$l" "AGENTS.md" "with a project CLAUDE.md, AGENTS.md is not read"
assert_contains "$l" "docs/more.md" "an @import is counted"; lacks "$l" "docs/example.md" "an @path in a code span is not an import"
assert_contains "$l" "rules/a.md" "a rule without paths is counted"; lacks "$l" "rules/b.md" "a path-scoped rule is not"
printf '{"projectInstructions":"claude-md-and-agents-md"}' > "$C/settings.json"; out="$(rr)"
assert_contains "$(part loaded)" "~/AGENTS.md" "the setting that reads both is honoured"; printf '{}' > "$C/settings.json"

echo "paths"
mkdir -p "$HOME/My Notes"; printf 'x\n' > "$P/docs/real.md"; : > "$C/skills/demo/scripts/ok.sh"
printf 'Read `docs/real.md`, `docs/gone.md:12`, `~/gone/tool.sh`, `src/<name>/x.ts`, `/api/users`, `~/My Notes/a.md`, `https://e.com/a/b.md` and `/help`.\n' > "$P/CLAUDE.md"
printf 'Use `ops/gate.sh`.\n' >> "$C/CLAUDE.md"
printf -- '---\nname: demo\ndescription: demo skill\n---\nRun `scripts/ok.sh` then `scripts/lost.sh`.\n' > "$C/skills/demo/SKILL.md"
out="$(rr)"; m="$(part 'paths named')"
for x in "docs/gone.md" "~/gone/tool.sh" "scripts/lost.sh"; do assert_contains "$m" ": $x" "not found: $x"; done
for x in real.md "~/My" "<name>" /api/users e.com /help ok.sh gate.sh; do lacks "$m" "$x" "quiet about $x"; done
assert_contains "$m" "not checked: 1 relative" "a relative path in a user-level file is reported as not checked"

echo "shouting"
printf 'NEVER do it. ALWAYS ask. This is CRITICAL.\n```\nMUST not count\n```\nThe `NEVER` flag, never mind.\n' > "$C/commands/loud.md"
out="$(rr)"; assert_contains "$(part shouting)" "   3  ~/.claude/commands/loud.md" "capital words are counted per file, code and lower case are not"

echo "a report, not a gate"
before="$(find "$HOME/work" "$C" -type f -not -path '*/.git/*' -exec cksum {} + | sort)"; out="$(rr)"
assert_eq "$before" "$(find "$HOME/work" "$C" -type f -not -path '*/.git/*' -exec cksum {} + | sort)" "it changes nothing"
lacks "$out" "small steps" "it never prints the text of a rule"
printf 'not json' > "$C/settings.json"; assert_exit 0 "broken settings: exit 0" bash "$RR" --dir "$P" --claude-dir "$C"
assert_contains "$(rr)" "not valid JSON" "and it says so"
assert_exit 0 "a missing folder: exit 0" bash "$RR" --dir "$T/nowhere"; assert_contains "$(bash "$RR" --dir "$T/nowhere")" "nothing was checked" "and it does not look like a clean result"
assert_exit 0 "an unknown flag: exit 0" bash "$RR" --wat; assert_exit 0 "an empty setup: exit 0" bash "$RR" --dir "$P" --claude-dir "$T/none"
finish
