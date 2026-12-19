#!/usr/bin/env bash
# Docs parity: links resolve, every pack command is documented and has a summary, versions agree, no personal paths.
. "$(dirname "$0")/lib.sh"
cd "$ROOT" || exit 1

echo "relative links in README and docs resolve"
broken=""
for f in README.md CONTRIBUTING.md docs/*.md docs/tools/*.md docs/ci/*.md; do
  [ -f "$f" ] || continue
  dir="$(dirname "$f")"
  while IFS= read -r l; do
    case "$l" in http*|'#'*|mailto:*) continue ;; esac
    p="${l%%#*}"; [ -n "$p" ] || continue
    [ -e "$dir/$p" ] || broken="$broken $f->$l"
  done < <(grep -oE '\]\([^)]+\)' "$f" | sed 's/^](//; s/)$//')
done
assert_eq "" "$broken" "no broken relative link"

echo "every kit-<name> command has a summary and is documented"
for f in bin/kit-*; do
  n="${f#bin/kit-}"
  grep -q '^# kit-summary: ' "$f" && ok "kit-$n has a kit-summary line" || bad "kit-$n has no '# kit-summary:' line"
  grep -rqF "kit $n" README.md docs && ok "kit $n is documented" || bad "kit $n is not mentioned in README or docs"
  [ -x "$f" ] && ok "kit-$n is executable" || bad "kit-$n is not executable"
done

echo "versions agree"
v="$(bash bin/kit --version | awk '{print $2}')"
assert_eq "$v" "$(python3 -I -c 'import json; print(json.load(open(".claude-plugin/plugin.json"))["version"])')" "plugin.json"
assert_contains "$(cat packaging/homebrew/mypovonai-claude-kit.rb)" "v$v.tar.gz" "the formula template points at v$v"
assert_contains "$(cat CHANGELOG.md)" "## v$v" "CHANGELOG has a v$v section"
echo "no leftover personal or machine paths in tracked docs"
case "$(grep -rlE --exclude-dir=__pycache__ '/Use''rs/[a-z]|C:\\Users' README.md docs bin lib hooks ci .github 2>/dev/null | tr '\n' ' ')" in "") ok "none" ;; *) bad "a home path is committed" ;; esac
finish
