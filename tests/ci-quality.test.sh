#!/usr/bin/env bash
# Phase 4: the ci/ scripts behind the reusable workflows (ai-review, pr-quality). Needs node; skipped without it.
. "$(dirname "$0")/lib.sh"
if ! command -v node >/dev/null 2>&1; then skip "node is not installed: ci/ scripts not tested"; finish; exit $?; fi
AR="$ROOT/ci/ai-review"; PQ="$ROOT/ci/pr-quality"
PQN="$PQ"; command -v cygpath >/dev/null 2>&1 && PQN="file:///$(cygpath -m "$PQ")"   # node -e code: Git Bash does not rewrite a path in it, and ESM wants a file URL on Windows
nl() { printf '%s\n' "$@"; }
tab() { printf '%s\t%s\n' "$1" "$2"; }

echo "risky-paths (fail closed)"
risky() { node "$AR/risky-paths.mjs"; }
assert_eq "" "$(tab A docs/guide.md | risky)" "a new doc is safe"
assert_eq "" "$(tab M README.md | risky)" "markdown is safe"
assert_eq "src/a.test.ts" "$(tab A src/a.test.ts | risky)" "a newly added test can execute and needs review"
assert_eq "skills/example/SKILL.md" "$(tab A skills/example/SKILL.md | risky)" "agent instructions need review"
assert_eq "src/a.test.ts" "$(tab M src/a.test.ts | risky)" "a MODIFIED test is reviewed (a guard may be a test file)"
assert_eq "src/a.test.ts" "$(tab D src/a.test.ts | risky)" "a DELETED test is reviewed"
assert_eq "src/a.ts" "$(tab M src/a.ts | risky)" "source is reviewed"
assert_eq ".github/PROMPT.md" "$(tab M .github/PROMPT.md | risky)" "markdown under .github/ is never exempt (the gate's own prompt)"
assert_eq ".github/workflows/ci.yml" "$(tab M .github/workflows/ci.yml | risky)" "a workflow is reviewed"
assert_eq "docs/../etc/x.md" "$(tab A docs/../etc/x.md | risky)" "a path with .. is reviewed"
assert_eq "src/a.test.ts" "$(printf 'src/a.test.ts\n' | risky)" "a bare path (unknown status) counts as modified"
assert_eq "x.ts" "$(printf 'A\tdocs/a.md\nM\tx.ts\n' | risky)" "a mixed diff reports only the risky path"

echo "size-stamp (a stamp may stand in for a review of a huge diff)"
stamp() { printf '%s' "$1" | AI_REVIEW_STAMP_CREATORS="$2" node "$AR/size-stamp.mjs" >/dev/null 2>&1; echo $?; }
S1='[{"context":"kit/review","state":"success","created_at":"2026-01-02T00:00:00Z","id":2,"creator":{"login":"Maint"}}]'
assert_eq 0 "$(stamp "$S1" maint)" "a success stamp by an allowed account passes (case-insensitive)"
assert_eq 1 "$(stamp "$S1" other)" "a stamp by anyone else does not"
assert_eq 1 "$(stamp "$S1" '')" "no creators configured = refuse (fail closed)"
assert_eq 1 "$(stamp '[]' maint)" "no stamp = refuse"
assert_eq 1 "$(stamp 'not json' maint)" "unreadable statuses = refuse"
S2='[{"context":"kit/review","state":"success","created_at":"2026-01-02T00:00:00Z","id":2,"creator":{"login":"maint"}},{"context":"kit/review","state":"failure","created_at":"2026-01-03T00:00:00Z","id":3,"creator":{"login":"maint"}}]'
assert_eq 1 "$(stamp "$S2" maint)" "a NEWER failure stamp wins over an older success"

echo "AI review uses an exact-head approval on fork PRs"
WFY="$ROOT/.github/workflows/ai-review.yml"; fg="$(sed -n '/^  fork-gate:/,$p' "$WFY")"
assert_contains "$fg" 'commits/$HEAD/statuses' "fork approval is bound to the declared head"
assert_contains "$fg" 'pulls/$PR' "fork workflow checks that the submitted head is still current"
assert_contains "$fg" "size-stamp.mjs" "the fork gate demands an allowlisted author for the approval status"
assert_contains "$(cat "$WFY")" "steps.verdict.outputs.passed == 'true'" "review labeling requires an explicit passing verdict"
echo "AI review once: the documented caller does not review every push; a re-review label asks again"
case "$(sed -n '/^[[:space:]]*types:/p' "$ROOT/docs/ci/ai-review.md")" in *synchronize*) bad "the caller types list still has synchronize" ;; *) ok "the caller types list has no synchronize" ;; esac
# GitHub counts a SKIPPED required check as passed. A job the called workflow skips by itself (label, draft) would therefore
# turn "AI review" green on a head nobody reviewed. So every filter sits on the caller job (then the inner checks are never
# created and stay pending), and this evaluates the documented filter for each event.
cat > "$T/caller-if.mjs" <<'CALLER_JS'
import { readFileSync } from 'node:fs';
const expr = readFileSync(process.argv[2], 'utf8').match(/\n    if: >-\n((?:      .*\n)+)    uses:/)?.[1];
if (!expr) { console.log('no caller filter documented'); process.exit(1); }
const same = 'o/r';
const pr = (action, x = {}) => ({ event_name: 'pull_request_target', repository: same, event: { action, label: { name: x.label ?? null }, changes: { base: x.base ?? null }, pull_request: { draft: !!x.draft, head: { repo: { full_name: x.fork ? 'f/r' : same } } } } });
const runs = (github) => !!new Function('github', `return (${expr});`)(github);
const cases = [
  ['opened', pr('opened'), true], ['reopened', pr('reopened'), true], ['marked ready', pr('ready_for_review'), true],
  ['re-review label', pr('labeled', { label: 're-review' }), true], ['any other label', pr('labeled', { label: 'docs' }), false],
  ['any label on a fork', pr('labeled', { label: 'docs', fork: true }), true],
  ['draft opened', pr('opened', { draft: true }), false], ['re-review on a draft', pr('labeled', { label: 're-review', draft: true }), false],
  ['title edited', pr('edited'), false], ['base branch changed', pr('edited', { base: { ref: {} } }), true],
  ['merge queue', { event_name: 'merge_group', repository: same, event: { action: 'checks_requested' } }, true],
];
const wrong = cases.filter(([, g, want]) => runs(g) !== want).map(([n]) => n);
console.log(wrong.length ? `wrong for: ${wrong.join(', ')}` : 'ok');
CALLER_JS
assert_eq ok "$(node "$T/caller-if.mjs" "$ROOT/docs/ci/ai-review.md")" "the documented caller runs a review exactly when one is due (11 events)"
jobs_if="$(sed -n '/^jobs:/,$p' "$WFY" | grep -E '^    if:')"
case "$jobs_if" in *label*|*draft*) bad "a job in the called workflow skips itself by label or draft: a skipped required check passes" ;; *) ok "no job in the called workflow skips itself by label or draft" ;; esac
assert_contains "$(printf '%s' "$fg" | grep -E '^    if:')" "github.event_name != 'merge_group'" "the fork gate does not run (and fail) in the merge queue"
for c in "AI review classify" "AI review" "AI review fork gate"; do assert_contains "$(cat "$ROOT/docs/ci/ai-review.md")" "\`review / $c\`" "the docs say to require: $c"; done
assert_contains "$(cat "$WFY")" "remove-label re-review" "the re-review label is consumed by the run"
echo "review.mjs (gate on the model's findings; review-only)"
OUT="$T/claude-out.json"
MOCK="$T/mock-fetch.mjs"
cat > "$MOCK" <<'MOCK_JS'
globalThis.fetch = async () => ({
  ok: process.env.MOCK_POST_FAIL !== '1',
  status: process.env.MOCK_POST_FAIL === '1' ? 500 : 201,
  text: async () => ''
});
MOCK_JS
# ESM preloads take a file URL. Let native Node encode its native path so
# both Windows drive letters and characters such as spaces are valid.
MOCK_URL="$(node -p 'require("node:url").pathToFileURL(process.argv[1]).href' "$MOCK")"
rv() { # <FAIL_CLOSED> ; reads $OUT ; prints exit code
  GITHUB_TOKEN=t GITHUB_REPOSITORY=o/r PR_NUMBER=1 HEAD_SHA=abc CLAUDE_OUTPUT="$OUT" GITHUB_OUTPUT="$T/gh-output" GITHUB_API_URL=http://127.0.0.1:9 FAIL_CLOSED="$1" node --import "$MOCK_URL" "$AR/review.mjs" >/dev/null 2>&1; echo $?; }
env_json() { python3 -I -c 'import json,sys; print(json.dumps({"result": sys.argv[1]}))' "$1" > "$OUT"; }
: > "$T/gh-output"
env_json '{"summary":"ok","findings":[{"file":"a.ts","line":1,"severity":"warning","category":"slop","comment":"x"}]}'
assert_eq 0 "$(rv true)" "no criticals passes"
assert_contains "$(cat "$T/gh-output")" "passed=true" "and reports passed=true"
: > "$T/gh-output"
assert_eq 1 "$(MOCK_POST_FAIL=1 rv true)" "an unpublished review is not a pass"
assert_eq "" "$(cat "$T/gh-output")" "failed publication never emits a pass"
env_json '{"summary":"bad","findings":[{"file":"a.ts","line":1,"severity":"critical","category":"auth","comment":"x"}]}'
assert_eq 1 "$(rv true)" "a critical finding blocks"
env_json '```json
{"summary":"fenced","findings":[]}
```'
assert_eq 0 "$(rv true)" "a fenced JSON answer is parsed"
env_json 'Sure! Looks fine to me.'
assert_eq 1 "$(rv true)" "prose instead of JSON fails closed"
assert_eq 0 "$(rv false)" "...and passes with FAIL_CLOSED=false (advisory)"
env_json '{"summary":"s","findings":[{"file":"a.ts","line":1,"severity":"catastrophic","category":"other","comment":"x"}]}'
assert_eq 1 "$(rv true)" "an undefined severity counts as critical under fail-closed"
echo 'not even json' > "$OUT"
assert_eq 1 "$(rv true)" "an unreadable CLI envelope fails closed"
env_json ''
assert_eq 1 "$(rv true)" "an empty model result fails closed"

echo "pr-body-check"
node --input-type=module -e '
import { checkPrBody, closedIssues, isTestFile } from "'"$PQN"'/pr-body-check.mjs";
const good = "## Verified\nran the suite, 12 pass\n\n## Not verified\nthe mobile flow\n\n## Risk if wrong\nnothing is lost; revert is one commit\n";
let n = 0, bad = (m) => { console.log("FAIL " + m); n++; };
const eq = (a, b, m) => { if (JSON.stringify(a) !== JSON.stringify(b)) bad(m + " got " + JSON.stringify(a)); else console.log("  ok   " + m); };
eq(checkPrBody({ body: good }), [], "a complete body passes");
eq(checkPrBody({ body: "## Verified\nx\n" }).length, 2, "missing sections are reported");
eq(checkPrBody({ body: good.replace("ran the suite, 12 pass", "TBD") }).length, 1, "a placeholder section is empty");
eq(checkPrBody({ body: good + "\nthis should work\n" }).length, 1, "a hedge word is reported");
eq(checkPrBody({ body: good + "```\nprobably\n```\n" }), [], "a hedge inside a code fence is ignored");
eq(checkPrBody({ body: good, title: "fix: crash", files: ["src/a.ts"] }).length, 2, "a fix PR needs a Mutation check and a test file");
eq(checkPrBody({ body: good + "\n## Mutation check\nreverted the fix; the new test failed with: expected 2 got 1\n", title: "fix: crash", files: ["src/a.ts", "src/a.test.ts"] }), [], "a complete fix PR passes");
eq(checkPrBody({ body: good, branch: "fix/crash", files: ["tests/x.test.sh"] }).length, 1, "a fix branch is a fix PR (the missing Mutation check)");
eq(checkPrBody({ body: good, linkedFindings: [7], files: ["a.test.ts"] }).length, 2, "closing a review-finding needs a Test and a Guard line");
eq(checkPrBody({ body: good + "\n- [x] Test: a.test.ts\n- [x] Guard: lint rule no-x\n", linkedFindings: [7], files: ["a.test.ts"] }), [], "a review-finding with both lines passes");
eq(closedIssues("Fixes #3, closes #4 and resolves: #5, also fixed #3"), [3, 4, 5], "closing keywords are read, deduplicated");
eq(isTestFile("tests/x.test.sh") && isTestFile("a/__tests__/b.js") && !isTestFile("src/a.ts"), true, "test-file detection");
process.exit(n ? 1 : 0);
' > "$T/pb.out" 2>&1;rc=$?
cnt="$(grep -c '^  ok' "$T/pb.out")"; for _ in $(seq 1 "$cnt"); do PASS=$((PASS+1)); done; printf '  ok   pr-body-check unit cases (%s)\n' "$cnt"
if [ "$rc" != 0 ]; then bad "pr-body-check unit cases: $(grep FAIL "$T/pb.out")"; fi
GOOD_BODY="$(printf '## Verified\nran it\n\n## Not verified\nnothing\n\n## Risk if wrong\nrevert\n')"
pbc() { PR_BODY="$1" PR_TITLE="${2:-feat: x}" PR_BRANCH=feat/x CHANGED_FILES="" PR_QUALITY_CONFIG="${3:-/nonexistent}" node "$PQ/pr-body-check.mjs" >/dev/null 2>&1; echo $?; }
assert_eq 0 "$(pbc "$GOOD_BODY")" "CLI: a good body exits 0"
assert_eq 1 "$(pbc "just words")" "CLI: a bad body exits 1"
printf '{"bodyCheckStrictFrom":"2999-01-01"}' > "$T/prq.json"
assert_eq 0 "$(pbc "just words" "feat: x" "$T/prq.json")" "CLI: before bodyCheckStrictFrom problems are only warnings (adoption grace)"
printf '{"bodyCheckStrictFrom":"2000-01-01"}' > "$T/prq.json"
assert_eq 1 "$(pbc "just words" "feat: x" "$T/prq.json")" "CLI: after it they fail"

echo "slop-guard (baseline can only shrink)"
SG="$PQ/slop-guard.mjs"; SR="$T/slop"; mkdir -p "$SR/src"
printf 'export function a() {\n  console.log("x");\n  const v: any = 1; // TODO fix\n  return v;\n}\n' > "$SR/src/a.ts"
printf '{"roots":["src"]}' > "$SR/.pr-quality.json"
sg() { node "$SG" --root "$SR" "$@" 2>&1; }
assert_contains "$(sg --list)" "4 violation(s)" "console.log, any, a TODO without an issue and an unused export are found"
assert_eq 1 "$(sg >/dev/null; echo $?)" "no baseline yet = fail (create it once with --update --init)"
assert_contains "$(sg --update --init)" "baseline created" "--update --init creates the baseline"
assert_contains "$(sg)" "none new" "a clean run passes"
printf 'export function a() {\n  console.log("x");\n  const v: any = 1; // TODO fix\n  console.log("new");\n  return v;\n}\n' > "$SR/src/a.ts"
out="$(sg)"; rc=$?; assert_eq 1 "$rc" "a NEW violation fails"; assert_contains "$out" "NEW" "and is named"
assert_contains "$(sg --update; true)" "refusing to update" "--update refuses to add an id (the baseline only shrinks)"
printf 'export function a() {\n  const v: any = 1; // TODO fix\n  return v;\n}\n' > "$SR/src/a.ts"
out="$(sg)"; rc=$?; assert_eq 1 "$rc" "a FIXED violation still in the baseline fails"; assert_contains "$out" "FIXED but still in the baseline" "and says so"
assert_contains "$(sg --update)" "shrunk" "--update shrinks the baseline"
assert_contains "$(sg)" "none new" "clean again"
printf 'function b() {\n  // pq-allow(no-console): the CLI prints on purpose\n  console.log("x");\n  return 1;\n}\n' > "$SR/src/b.ts"
assert_contains "$(sg)" "none new" "an inline pq-allow(rule): reason is honoured"
rm "$SR/src/b.ts"
# base-root: the PR may not hand itself a bigger baseline
BR="$T/slop-base"; mkdir -p "$BR/src"; cp "$SR/.pr-quality.json" "$BR/"; printf 'export const z = 1;\n' > "$BR/src/z.ts"
(cd "$BR" && node "$SG" --root "$BR" --update --init >/dev/null 2>&1)
out="$(node "$SG" --root "$SR" --base-root "$BR" 2>&1)"; rc=$?
assert_eq 1 "$rc" "--base-root: violations the base branch's baseline lacks fail even if the PR baseline lists them"
assert_contains "$out" "does not" "--base-root: the PR baseline holding extra ids is named"

echo "capability-ratchet"
CRT="$PQ/capability-ratchet.mjs"; CB="$T/cb"; CP="$T/cp"
mkdir -p "$CB/capabilities/baselines" "$CP/capabilities/baselines"
printf '{"ids":["a","b"]}' > "$CB/capabilities/baselines/x.json"
printf '{"ids":["a"]}' > "$CP/capabilities/baselines/x.json"
assert_exit 0 "a shrinking baseline passes" node "$CRT" --base "$CB" --pr "$CP"
printf '{"ids":["a","b","c"]}' > "$CP/capabilities/baselines/x.json"
assert_exit 1 "a growing baseline fails" node "$CRT" --base "$CB" --pr "$CP"
printf '{"ids":["a"]}' > "$CP/capabilities/baselines/x.json"; printf '{"ids":["n"]}' > "$CP/capabilities/baselines/new.json"
assert_exit 1 "after adoption a NEW non-empty baseline file fails" node "$CRT" --base "$CB" --pr "$CP"
rm "$CP/capabilities/baselines/new.json"; printf 'garbage' > "$CP/capabilities/baselines/x.json"
assert_exit 1 "an invalid baseline file is an error, never 'empty'" node "$CRT" --base "$CB" --pr "$CP"
mkdir -p "$T/cb-empty"; printf '{"ids":["a","b","c"]}' > "$CP/capabilities/baselines/x.json"
assert_exit 0 "the adoption PR (the base has no baselines) may seed them" node "$CRT" --base "$T/cb-empty" --pr "$CP"
assert_exit 2 "missing arguments are a usage error" node "$CRT"
finish
