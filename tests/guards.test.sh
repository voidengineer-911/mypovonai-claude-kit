#!/usr/bin/env bash
# Round 2: guards read commands the way the shell does (newlines, subshells, env prefixes, absolute git paths),
# -n semantics are per subcommand, KIT_DISABLED_HOOKS switches a hook off at runtime.
. "$(dirname "$0")/lib.sh"

nl=$'\n'

echo "split + normalise: block-git-add-all"
for c in 'git add *' '(git add -A)' "cd x${nl}git add -A" '{ git add .; }' 'FOO=1 git add -A' '/usr/bin/git add .' 'true && git add -A' 'echo hi | git add .' "echo ok${nl}${nl}git -C /tmp add --all"; do
  assert_eq 2 "$(run_hook block-git-add-all "$(json_bash "$c")")" "blocks: $(printf '%s' "$c" | tr '\n' '~')"
done
for c in 'git add a.txt b.txt' "git commit -m \"line one${nl}git add -A\"" "cat > f <<'EOF'${nl}git add -A${nl}EOF" 'git add -- src/x.ts'; do
  assert_eq 0 "$(run_hook block-git-add-all "$(json_bash "$c")")" "allows: $(printf '%s' "$c" | tr '\n' '~')"
done

echo "split + normalise: block-pkill-pattern / block-stash-pop"
assert_eq 2 "$(run_hook block-pkill-pattern "$(json_bash "echo${nl}pkill -f node")")" "blocks a kill-by-name on the second line"
assert_eq 2 "$(run_hook block-pkill-pattern "$(json_bash '(killall node)')")" "blocks a subshelled killall"
assert_eq 2 "$(run_hook block-pkill-pattern "$(json_bash 'X=1 /usr/bin/pkill -f x')")" "blocks env prefix + absolute path"
assert_eq 0 "$(run_hook block-pkill-pattern "$(json_bash 'echo pkill')")" "allows the word as an argument"
assert_eq 2 "$(run_hook block-stash-pop "$(json_bash '/usr/bin/git stash pop')")" "blocks /usr/bin/git stash pop"
assert_eq 2 "$(run_hook block-stash-pop "$(json_bash 'FOO=1 git stash pop')")" "blocks FOO=1 git stash pop"
assert_eq 2 "$(run_hook block-stash-pop "$(json_bash "cd x${nl}git stash")")" "blocks a bare git stash on line 2"
assert_eq 0 "$(run_hook block-stash-pop "$(json_bash 'git stash push -m wip')")" "allows stash push -m"

echo "block-no-verify: -n only means no-verify for commit/am"
for c in 'git commit -nm x' 'git commit -n -m x' 'git -C dir commit -n' 'git -c user.name=a commit -an' 'git am -n' 'FOO=1 git commit --no-verify' "cd x${nl}git commit --no-verify -m m" '(git push --no-verify)'; do
  assert_eq 2 "$(run_hook block-no-verify "$(json_bash "$c")")" "blocks: $c"
done
for c in 'git push -n' 'git push --dry-run' 'git cherry-pick -n abc' 'git revert -n abc' 'git -C dir log -n 3' 'git commit -am "fix n"' 'git commit -m "x" --amend'; do
  assert_eq 0 "$(run_hook block-no-verify "$(json_bash "$c")")" "allows: $c"
done

echo "block-root-checkout-commit through normalisation"
repo="$(make_repo guardrepo)"
assert_eq 2 "$(run_hook block-root-checkout-commit "$(json_bash "echo x${nl}git commit -m x" "$repo")")" "blocks a commit on line 2 in the root"
assert_eq 2 "$(run_hook block-root-checkout-commit "$(json_bash "FOO=1 /usr/bin/git -C $repo commit -m x" /)")" "blocks env + abs path + -C"

echo "KIT_DISABLED_HOOKS switches a hook off at runtime"
export KIT_DISABLED_HOOKS="block-stash-pop, block-git-add-all.sh"
assert_eq 0 "$(run_hook block-stash-pop "$(json_bash 'git stash pop')")" "disabled hook allows what it would block"
assert_eq 0 "$(run_hook block-git-add-all "$(json_bash 'git add -A')")" "name with .sh and spaces also works"
assert_eq 2 "$(run_hook block-no-verify "$(json_bash 'git commit --no-verify')")" "other hooks keep blocking"
unset KIT_DISABLED_HOOKS
assert_eq 2 "$(run_hook block-stash-pop "$(json_bash 'git stash pop')")" "re-enabled when the variable is cleared"

echo "post-merge-auto-cleanup is gated by KIT_TRUSTED_ORGS"
printf '#!/bin/sh\necho "$@" >> "%s"\n' "$T/hyg2.log" > "$T/hyg2"
export POST_MERGE_HYGIENE_BIN="$T/hyg2"; rm -f "$T/hyg2.log"
run_hook post-merge-auto-cleanup "$(json_bash 'gh pr merge 5 -R acme/app' "$T")" >/dev/null; sleep 1
assert_no_file "$T/hyg2.log" "default (no trusted orgs): does nothing"
export KIT_TRUSTED_ORGS="other"
run_hook post-merge-auto-cleanup "$(json_bash 'gh pr merge 5 -R acme/app' "$T")" >/dev/null; sleep 1
assert_no_file "$T/hyg2.log" "owner not in the list: does nothing"
export KIT_TRUSTED_ORGS="acme"
run_hook post-merge-auto-cleanup "$(json_bash 'gh pr merge 5 -R acme/app' "$T")" >/dev/null; sleep 1
assert_contains "$(cat "$T/hyg2.log" 2>/dev/null)" "--repo acme/app" "trusted owner: sweep starts"
unset POST_MERGE_HYGIENE_BIN KIT_TRUSTED_ORGS

echo "sessions-live without jq says so"
mkdir -p "$T/nojq"; ln -s /bin/bash "$T/nojq/bash"
out="$(PATH="$T/nojq" /bin/bash "$ROOT/bin/sessions-live.sh" 2>&1)"; rc=$?
if [ ! -x /usr/bin/jq ]; then assert_eq 1 "$rc" "exits 1 without jq"; assert_contains "$out" "jq is required" "clear message"; else ok "skipped: /usr/bin/jq exists on this host"; fi

finish
