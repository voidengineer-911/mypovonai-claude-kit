#!/usr/bin/env bash
# kit rules-report: the four lists, the ways a normal setup must stay quiet, and "a report is never a gate".
# shellcheck disable=SC2088  # the report prints a literal ~
. "$(dirname "$0")/lib.sh"
RR="$ROOT/bin/kit-rules-report"; C="$HOME/.claude"; P="$HOME/work/app"
rr() { bash "$RR" --dir "$P" --claude-dir "$C" 2>&1; }
part() { printf '%s\n' "$out" | awk -v h="$1" 'index($0, h) == 1 {on = 1; next} /^$/ {on = 0} on'; }
part_of() { out="$(rr)"; part "$1"; }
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
setting() { printf '{"pluginConfigs":{"%s":{"options":{"instructionFiles":"%s"}}}}' "$1" "$2"; }
for id in cc-plugin-agents-md@builtin agents-md@builtin; do
  setting "$id" claude-md-and-agents-md > "$C/settings.json"; assert_contains "$(part_of loaded)" "~/AGENTS.md" "$id: the setting that reads both is honoured"
done
printf '{}' > "$C/settings.json"; setting cc-plugin-agents-md@builtin claude-md-and-agents-md > "$P/.claude/settings.json"
lacks "$(part_of loaded)" "AGENTS.md" "Claude Code ignores that setting in a project, and so does the report"; rm "$P/.claude/settings.json"
mv "$P/CLAUDE.md" "$T/kept.md"; assert_contains "$(part_of loaded)" "~/AGENTS.md" "without a project CLAUDE.md, AGENTS.md is read"
setting cc-plugin-agents-md@builtin claude-md > "$C/settings.json"; lacks "$(part_of loaded)" "AGENTS.md" "claude-md: AGENTS.md is never read"
mv "$T/kept.md" "$P/CLAUDE.md"; setting cc-plugin-agents-md@builtin managed-only > "$C/settings.json"; lacks "$(part_of loaded)" ".md" "managed-only: none of these files load"
printf '{"claudeMdExcludes":"**/AGENTS.md"}' > "$C/settings.json"; out="$(rr)"
assert_contains "$(part loaded)" "~/.claude/CLAUDE.md" "an exclude that is not a list excludes nothing"; assert_contains "$out" "is not a list" "and the report says so"
printf '{}' > "$C/settings.json"

echo "paths"
mkdir -p "$HOME/My Notes"; printf 'x\n' > "$P/docs/real.md"; : > "$C/skills/demo/scripts/ok.sh"
printf 'Read `docs/real.md`, `docs/gone.md:12`, `~/gone/tool.sh`, `src/<name>/x.ts`, `/api/users`, `~/My Notes/a.md`, `https://e.com/a/b.md` and `/help`.\n' > "$P/CLAUDE.md"
printf 'Use `ops/gate.sh`.\n' >> "$C/CLAUDE.md"
printf -- '---\nname: demo\ndescription: demo skill\n---\nRun `scripts/ok.sh` then `scripts/lost.sh`.\n' > "$C/skills/demo/SKILL.md"
out="$(rr)"; m="$(part 'paths named')"
for x in "docs/gone.md" "~/gone/tool.sh" "scripts/lost.sh"; do assert_contains "$m" ": $x" "not found: $x"; done
for x in real.md "~/My" "<name>" /api/users e.com /help ok.sh gate.sh; do lacks "$m" "$x" "quiet about $x"; done
assert_contains "$m" "not checked: 1 relative" "a relative path in a user-level file is reported as not checked"

mkdir -p "$C/skills/other/references"; printf 'x\n' > "$C/skills/other/SKILL.md"; printf 'x\n' > "$C/skills/other/references/shared.md"
printf 'Read `references/shared.md`.\n' >> "$C/skills/demo/SKILL.md"
printf 'Send `application/vnd.api`, see `vercel/next.js`, `origin/release.v1` and `github.com/a/b.git`. Use `~/k/sk-abcDEF123456.txt`.\n' >> "$P/CLAUDE.md"
m="$(part_of 'paths named')"
for x in vnd.api next.js release.v1 b.git shared.md; do lacks "$m" "$x" "quiet about $x"; done
HEX=0123456789abcdef0123456789abcdef; GL=glpat; printf 'Use `~/k/%s.txt`, `~/k/%s-Ab1Cd2Ef3Gh4Ij5K.txt` and `~/k/Ab1Cd2Ef3Gh4Ij5Kl6Mn7.txt`.\n' "$HEX" "$GL" >> "$P/CLAUDE.md"
h="$(part_of 'paths named')"; for x in "$HEX" "$GL-" Ab1Cd2; do lacks "$h" "$x" "a random-looking name is not printed: ${x%%[0-9]*}..."; done
assert_contains "$h" "CLAUDE.md line 3" "the report gives its line instead"
assert_contains "$m" "5 names whose first folder is not here" "but it counts them (and the second half of a path with a space), because a removed folder looks the same"
lacks "$m" "sk-abc" "a name that looks like a secret is not printed"; assert_contains "$m" "name hidden" "but the report says there is one"

echo "hostile files"
soon() { perl -e 'alarm shift; exec @ARGV' 15 bash "$RR" --dir "$P" --claude-dir "$C" >/dev/null 2>&1; }
{ printf '`'; head -c 200000 /dev/zero | tr '\0' .; printf 'x`\n'; } > "$C/commands/dots.md"; assert_exit 0 "200,000 dots in one code span" soon
rm "$C/commands/dots.md"
if [ "$(uname -s)" = Darwin ] || [ "$(uname -s)" = Linux ]; then   # Git Bash on Windows copies instead of linking and has no pipes
  ln -s .. "$C/rules/up"; ln -s .. "$C/rules/up2"; assert_exit 0 "links that lead back to their own folder" soon; rm "$C/rules/up" "$C/rules/up2"
  printf 'x\n' > "$C/commands/$(printf 'a\033[31m\nnote: forged').md"; printf 'NEVER\n' >> "$C/commands/$(printf 'a\033[31m\nnote: forged').md"; out="$(rr)"
  lacks "$out" "$(printf '\033')" "a control character in a file name is not printed"
  assert_eq 0 "$(printf '%s\n' "$out" | grep -c '^note: forged')" "a line break in a file name cannot start a line of its own"; rm "$C/commands/"*forged.md
  mkfifo "$C/rules/pipe.md"; assert_exit 0 "a pipe named like a rule" soon; rm "$C/rules/pipe.md"
fi
python3 -I -c 'import json; print(json.dumps({"claudeMdExcludes": ["*a" * 19 + str(i) for i in range(50000)]}))' > "$C/settings.json"
assert_exit 0 "50,000 exclude patterns" soon; assert_contains "$(rr)" "only the first 200" "and the report says it did not use them all"; printf '{}' > "$C/settings.json"
head -c 4200000 /dev/zero | tr '\0' a > "$C/rules/huge.md"; out="$(rr)"
lacks "$(part loaded)" "huge.md" "a file over 4 MiB is not counted, because Claude Code skips it"; assert_contains "$out" "over 4 MiB" "and the report says so"; rm "$C/rules/huge.md"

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
