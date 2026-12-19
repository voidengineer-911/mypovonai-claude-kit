#!/usr/bin/env bash
# Phase 7: kit memory (init, add, recall, lint), the SessionStart index hook, check-originality, encode-lesson (claude stubbed).
. "$(dirname "$0")/lib.sh"
B="$ROOT/bin"; M="$B/kit-memory"; export KIT_MEMORY_DIR="$T/mem"
mem() { bash "$M" "$@" 2>&1; }

echo "init"
assert_contains "$(mem init)" "created" "init creates the memory"
assert_file "$KIT_MEMORY_DIR/MEMORY.md" "the index exists"
assert_eq 3 "$(find "$KIT_MEMORY_DIR" -name '*.md' ! -name MEMORY.md | wc -l | tr -d ' ')" "three example lessons"
assert_eq 3 "$(grep -c '^- \[' "$KIT_MEMORY_DIR/MEMORY.md")" "each is indexed with one line"
assert_contains "$(mem lint)" "0 error(s)" "a fresh memory lints clean"
echo "my own line" >> "$KIT_MEMORY_DIR/MEMORY.md"; rm "$KIT_MEMORY_DIR/state-the-finish-line.md"
sed -i.bak '/state-the-finish-line/d' "$KIT_MEMORY_DIR/MEMORY.md"; rm -f "$KIT_MEMORY_DIR/MEMORY.md.bak"
out="$(mem init)"; assert_contains "$out" "already existed" "a second init does not recreate the index"
assert_contains "$(cat "$KIT_MEMORY_DIR/MEMORY.md")" "my own line" "and keeps what the user wrote"
assert_eq 3 "$(find "$KIT_MEMORY_DIR" -name '*.md' ! -name MEMORY.md | wc -l | tr -d ' ')" "it only restores the missing example"

echo "add"
assert_contains "$(mem add retry-with-backoff --title "Retry with backoff" --hook "never retry in a tight loop" --body "Use jittered backoff.")" "indexed" "add writes and indexes"
assert_contains "$(cat "$KIT_MEMORY_DIR/retry-with-backoff.md")" "name: Retry with backoff" "frontmatter name"
assert_contains "$(cat "$KIT_MEMORY_DIR/retry-with-backoff.md")" "Use jittered backoff." "the body"
assert_contains "$(cat "$KIT_MEMORY_DIR/MEMORY.md")" "[Retry with backoff](retry-with-backoff.md) - never retry in a tight loop" "one index line"
assert_exit 2 "an existing slug is refused (one file per theme)" bash "$M" add retry-with-backoff --title t --hook h
assert_exit 2 "an uppercase slug is refused" bash "$M" add Bad_Slug --title t --hook h
assert_exit 2 "a path-like slug is refused" bash "$M" add ../evil --title t --hook h
assert_exit 2 "a slug starting with MEMORY is refused" bash "$M" add MEMORY-x --title t --hook h
assert_exit 2 "--title and --hook are required" bash "$M" add some-slug
assert_exit 2 "a bad --type is refused" bash "$M" add other-slug --title t --hook h --type nope
printf 'from stdin\n' | bash "$M" add from-stdin --title "Stdin" --hook "body via stdin" >/dev/null 2>&1
assert_contains "$(cat "$KIT_MEMORY_DIR/from-stdin.md")" "from stdin" "the body can come from stdin"
assert_contains "$(mem add multi --title "Two
lines" --hook "a
b" --body x >/dev/null; cat "$KIT_MEMORY_DIR/MEMORY.md")" "[Two lines](multi.md) - a b" "newlines in a title or hook cannot break the one-line index"

echo "recall"
assert_contains "$(mem recall jittered)" "retry-with-backoff.md" "recall finds a lesson by its body"
assert_contains "$(mem recall BACKOFF)" "retry-with-backoff.md" "case-insensitive"
assert_eq 1 "$(bash "$M" recall zzzznothing >/dev/null 2>&1; echo $?)" "no match is exit 1"
assert_eq 1 "$(bash "$M" recall 'a.*b' >/dev/null 2>&1; echo $?)" "the query is a fixed string, not a regex"
assert_eq 1 "$(bash "$M" recall '[zzz' >/dev/null 2>&1; echo $?)" "a lone bracket is searched literally and does not crash"
assert_eq 2 "$(bash "$M" recall >/dev/null 2>&1; echo $?)" "no query is a usage error"

echo "lint"
echo "---
name: Orphan
description: not in the index
---
text" > "$KIT_MEMORY_DIR/orphan.md"
out="$(mem lint)"; rc=$?
assert_eq 1 "$rc" "an unindexed file is an error"; assert_contains "$out" "unindexed: orphan.md" "and named"
rm "$KIT_MEMORY_DIR/orphan.md"
echo '- [Ghost](ghost.md) - gone' >> "$KIT_MEMORY_DIR/MEMORY.md"
out="$(mem lint)"; rc=$?; assert_eq 1 "$rc" "a dangling index line is an error"; assert_contains "$out" "dangling" "and named"
sed -i.bak '/ghost.md/d' "$KIT_MEMORY_DIR/MEMORY.md"; rm -f "$KIT_MEMORY_DIR/MEMORY.md.bak"
body="Never retry a failed request in a tight loop because the dependency is already struggling. Use exponential backoff with jitter, cap the attempts, and surface the final error to the caller with the attempt count included."
printf -- '---\nname: Dup\ndescription: dup\n---\n%s\n' "$body" > "$KIT_MEMORY_DIR/dup-a.md"; printf -- '---\nname: Dup2\ndescription: dup\n---\n%s\n' "$body" > "$KIT_MEMORY_DIR/dup-b.md"
printf -- '- [Dup](dup-a.md) - d\n- [Dup2](dup-b.md) - d\n' >> "$KIT_MEMORY_DIR/MEMORY.md"
out="$(mem lint)"; rc=$?; assert_eq 1 "$rc" "two near-identical lessons are an error"; assert_contains "$out" "duplicate" "reported as a duplicate"
rm "$KIT_MEMORY_DIR"/dup-*.md; sed -i.bak '/dup-/d' "$KIT_MEMORY_DIR/MEMORY.md"; rm -f "$KIT_MEMORY_DIR/MEMORY.md.bak"
assert_contains "$(mem lint)" "0 error(s)" "clean again"
printf -- '# no frontmatter\njust text\n' > "$KIT_MEMORY_DIR/plain.md"; echo '- [Plain](plain.md) - p' >> "$KIT_MEMORY_DIR/MEMORY.md"
out="$(mem lint)"; assert_contains "$out" "plain.md has no frontmatter" "a missing frontmatter is a warning"
assert_eq 0 "$(bash "$M" lint >/dev/null 2>&1; echo $?)" "a warning alone does not fail"
assert_eq 1 "$(bash "$M" lint --strict >/dev/null 2>&1; echo $?)" "--strict fails on a warning"
# sub-index: a lesson linked only from MEMORY-<theme>.md is indexed; an unlinked sub-index warns
printf -- '---\nname: Deep\ndescription: d\n---\ndeep lesson text about queues\n' > "$KIT_MEMORY_DIR/deep.md"; echo '- [Deep](deep.md) - d' > "$KIT_MEMORY_DIR/MEMORY-queues.md"
out="$(mem lint)"; case "$out" in *"unindexed: deep.md"*) bad "a lesson in a sub-index was reported unindexed" ;; *) ok "a lesson linked from MEMORY-<theme>.md counts as indexed" ;; esac
assert_contains "$out" "MEMORY-queues.md is not linked from MEMORY.md" "an unreachable sub-index is a warning"
echo '- [Queues](MEMORY-queues.md) - queue lessons' >> "$KIT_MEMORY_DIR/MEMORY.md"
case "$(mem lint)" in *"not linked from MEMORY.md"*) bad "linked sub-index still warns" ;; *) ok "linking it clears the warning" ;; esac
# size limits
cp "$KIT_MEMORY_DIR/MEMORY.md" "$T/MEMORY.keep"
python3 -I -c 'import sys; print("\n".join("- [x](plain.md) - filler line number %d to grow the index" % i for i in range(380)))' >> "$KIT_MEMORY_DIR/MEMORY.md"
out="$(mem lint)"; assert_contains "$out" "soft limit" "an index over ~17 KB warns and says to split it"
python3 -I -c 'import sys; print("\n".join("- [x](plain.md) - filler line number %d to grow the index well past the limit" % i for i in range(600)))' >> "$KIT_MEMORY_DIR/MEMORY.md"
out="$(mem lint)"; rc=$?; assert_eq 1 "$rc" "an index over ~24 KB is an error"; assert_contains "$out" "split a theme" "with the fix"
echo "$(printf 'x%.0s' $(seq 1 250))" >> "$T/long.line"
cp "$T/MEMORY.keep" "$KIT_MEMORY_DIR/MEMORY.md"; printf -- '- [L](plain.md) - %s\n' "$(cat "$T/long.line")" >> "$KIT_MEMORY_DIR/MEMORY.md"
assert_contains "$(mem lint)" "longer than 200" "an overlong index line warns"
cp "$T/MEMORY.keep" "$KIT_MEMORY_DIR/MEMORY.md"

echo "SessionStart index hook"
IH="$ROOT/hooks/memory-index.sh"
out="$(printf '{}' | KIT_MEMORY_INJECT=1 bash "$IH")"
assert_contains "$out" '"hookEventName": "SessionStart"' "the hook emits SessionStart JSON"
assert_contains "$out" "Retry with backoff" "it carries the index lines"
case "$out" in *"jittered"*) bad "the hook injected a lesson body" ;; *) ok "only the index, never a lesson body" ;; esac
assert_eq "" "$(printf '{}' | KIT_MEMORY_INJECT=0 bash "$IH")" "index injection is opt-in"
assert_eq "" "$(printf '{}' | KIT_MEMORY_DIR="$T/none" bash "$IH")" "no memory = no output"
mkdir -p "$T/huge"; python3 -I -c 'print("z" * 30000)' > "$T/huge/MEMORY.md"
assert_contains "$(printf '{}' | KIT_MEMORY_INJECT=1 KIT_MEMORY_DIR="$T/huge" bash "$IH")" "index cut at" "a runaway index is cut with a note"
assert_eq "" "$(printf '{}' | KIT_DISABLED_HOOKS=memory-index bash "$IH")" "KIT_DISABLED_HOOKS switches it off"
assert_contains "$(bash "$M" snippet)" "kit memory recall" "the CLAUDE.md snippet prints"
assert_contains "$(bash "$M" snippet)" "kit memory lint" "and mentions lint"

echo "protect-config does not block the memory folder"
assert_eq 0 "$(printf '%s' "$(json_write Write "$HOME/.claude/memory/new.md" s)" | bash "$ROOT/hooks/protect-config.sh" >/dev/null 2>&1; echo $?)" "an agent may write ~/.claude/memory (only ~/.claude/kit and settings are protected)"
assert_eq 0 "$(printf '%s' "$(json_bash 'kit memory add a-b --title t --hook h')" | bash "$ROOT/hooks/protect-config.sh" >/dev/null 2>&1; echo $?)" "and may run kit memory"

echo "check-originality"
CO="$B/kit-check-originality"; mkdir -p "$T/orig"
printf 'alpha team deploys the checkout service with a canary rollout and watches error budgets for an hour before widening traffic to everyone\n' > "$T/orig/a.md"
printf 'beta team deploys the checkout service with a canary rollout and watches error budgets for an hour before widening traffic to everyone\n' > "$T/orig/b.md"
printf 'completely unrelated text about growing tomatoes in a small balcony garden with plenty of sunlight and regular watering through summer\n' > "$T/orig/c.md"
assert_eq 1 "$(bash "$CO" --dir "$T/orig" --fail-at 30 >/dev/null 2>&1; echo $?)" "a re-skinned duplicate (one word swapped) fails"
assert_eq 0 "$(bash "$CO" --dir "$T/orig" --fail-at 99 >/dev/null 2>&1; echo $?)" "below the threshold it passes"
assert_eq 0 "$(bash "$CO" --dir "$T/orig" --exclude 'a.md' >/dev/null 2>&1; echo $?)" "--exclude drops a file"
assert_eq 1 "$(bash "$CO" --dir "$T/orig" --fail-at 90 --entity alpha --entity beta >/dev/null 2>&1; echo $?)" "--entity blanks names so the re-skin scores 100%"
mkdir -p "$T/orig1"; echo "only one file here with enough words to make a few shingles of text ok" > "$T/orig1/a.md"
assert_eq 2 "$(bash "$CO" --dir "$T/orig1" >/dev/null 2>&1; echo $?)" "comparing nothing is exit 2, never a pass"
assert_eq 64 "$(bash "$CO" >/dev/null 2>&1; echo $?)" "--dir is required"

echo "encode-lesson (claude is a stub)"
EL="$B/kit-encode-lesson"; ST="$T/stub"; mkdir -p "$ST"; OUTD="$T/cand"
printf 'Never call eval on request data.\n' > "$T/lesson.md"
good='{"name":"no-eval","severity":"high","title":"eval on input","detail":"d","fix":"f","globs":["**/*.js"],"match_mode":"line-present","include_regex":"\\beval\\(","source_lesson":"x"}'
printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s\\n" "$STUB_ANSWER"\n' > "$ST/claude"; chmod +x "$ST/claude"
assert_contains "$(CLAUDE_BIN=/nonexistent/claude bash "$EL" "$T/lesson.md" --out "$OUTD" 2>&1)" "claude CLI was not found" "no claude: guidance, not a crash"
assert_eq 0 "$(CLAUDE_BIN=/nonexistent/claude bash "$EL" "$T/lesson.md" --out "$OUTD" >/dev/null 2>&1; echo $?)" "no claude: exit 0"
assert_no_file "$OUTD" "no claude: nothing written"
assert_eq 0 "$(STUB_ANSWER="$good" CLAUDE_BIN="$ST/claude" bash "$EL" "$T/lesson.md" --out "$OUTD" >/dev/null 2>&1; echo $?)" "a valid answer is written"
assert_file "$OUTD/no-eval.json" "as <name>.json"
assert_contains "$(cat "$OUTD/no-eval.json")" '"source_lesson": "lesson.md"' "with the source lesson recorded (not what the model claimed)"
assert_contains "$(STUB_ANSWER="$good" CLAUDE_BIN="$ST/claude" bash "$EL" "$T/lesson.md" --out "$OUTD" 2>&1)" "already exists" "an existing candidate is never overwritten"
rm -rf "$OUTD"
assert_eq 0 "$(STUB_ANSWER='```json
'"$good"'
```' CLAUDE_BIN="$ST/claude" bash "$EL" --text "a lesson" --out "$OUTD" >/dev/null 2>&1; echo $?)" "a fenced answer and --text work"
rm -rf "$OUTD"
assert_eq 3 "$(STUB_ANSWER='Sure, here you go!' CLAUDE_BIN="$ST/claude" bash "$EL" "$T/lesson.md" --out "$OUTD" >/dev/null 2>&1; echo $?)" "prose instead of JSON: exit 3"
assert_eq 3 "$(STUB_ANSWER='{"name":"bad","severity":"high","title":"t","detail":"d","fix":"f","globs":["*.js"],"match_mode":"line-present","include_regex":"(unclosed"}' CLAUDE_BIN="$ST/claude" bash "$EL" "$T/lesson.md" --out "$OUTD" >/dev/null 2>&1; echo $?)" "a regex that does not compile: exit 3"
assert_eq 3 "$(STUB_ANSWER='{"name":"../evil","severity":"high","title":"t","detail":"d","fix":"f","globs":["*.js"],"match_mode":"line-present","include_regex":"x"}' CLAUDE_BIN="$ST/claude" bash "$EL" "$T/lesson.md" --out "$OUTD" >/dev/null 2>&1; echo $?)" "a path-like name is rejected"
assert_eq 3 "$(STUB_ANSWER='{"name":"abs","severity":"high","title":"t","detail":"d","fix":"f","globs":["/etc/*"],"match_mode":"line-present","include_regex":"x"}' CLAUDE_BIN="$ST/claude" bash "$EL" "$T/lesson.md" --out "$OUTD" >/dev/null 2>&1; echo $?)" "an absolute glob is rejected"
assert_no_file "$OUTD" "none of the invalid answers wrote a file"
for mode in crash ratelimit empty; do
  make_claude_stub "$T/stub-$mode" "$mode"
  assert_eq 3 "$(CLAUDE_BIN="$T/stub-$mode/claude" bash "$EL" "$T/lesson.md" --out "$OUTD" >/dev/null 2>&1; echo $?)" "claude $mode: exit 3, nothing written"
done
assert_no_file "$OUTD" "a failed call leaves no candidate behind"
mkdir -p "$T/stub-argv"; printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s\\n" "$@" > "%s/argv.txt"\nexit 1\n' "$T" > "$T/stub-argv/claude"; chmod +x "$T/stub-argv/claude"
CLAUDE_BIN="$T/stub-argv/claude" bash "$EL" "$T/lesson.md" --out "$OUTD" >/dev/null 2>&1
args="$(cat "$T/argv.txt")"
assert_contains "$args" "--disallowedTools" "the model is called with no tools (it reads, it cannot act)"
assert_contains "$args" "--max-turns" "and one turn"
assert_eq 2 "$(bash "$EL" >/dev/null 2>&1; echo $?)" "no input is a usage error"
assert_eq 2 "$(bash "$EL" /nonexistent.md >/dev/null 2>&1; echo $?)" "a missing lesson file is a usage error"
mkdir -p "$T/code"; printf 'const a = eval(req.body);\nconst b = 1;\n' > "$T/code/x.js"; printf 'ok\n' > "$T/code/y.js"
STUB_ANSWER="$good" CLAUDE_BIN="$ST/claude" bash "$EL" "$T/lesson.md" --out "$OUTD" >/dev/null 2>&1
out="$(bash "$EL" --try "$OUTD/no-eval.json" "$T/code" 2>&1)"; rc=$?
assert_eq 1 "$rc" "--try exits 1 when the candidate matches"; assert_contains "$out" "x.js:1" "and names the line"
assert_eq 0 "$(bash "$EL" --try "$OUTD/no-eval.json" "$T/code/../orig" >/dev/null 2>&1; echo $?)" "--try on a clean tree exits 0"
printf '{"name":"need-guard","severity":"low","title":"t","detail":"d","fix":"f","globs":["*.js"],"match_mode":"file-present-absent","include_regex":"fetch\\\\(","absent_regex":"timeout"}' > "$T/c2.json"
printf 'fetch(url);\n' > "$T/code/z.js"; printf 'fetch(url, {timeout: 5});\n' > "$T/code/w.js"
out="$(bash "$EL" --try "$T/c2.json" "$T/code" 2>&1)"; assert_contains "$out" "z.js" "file-present-absent flags the file without the guard"
case "$out" in *"w.js"*) bad "the guarded file was flagged" ;; *) ok "and not the guarded one" ;; esac
finish
