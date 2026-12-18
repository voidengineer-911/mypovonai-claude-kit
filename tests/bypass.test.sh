#!/usr/bin/env bash
# 0.2.0 guard hardening: every bypass found in review, as a regression test, next to the safe form that must stay legal.
# (1) wrappers that run other commands, (2) --no-verify abbreviations and other hook switches, (3) whole-tree
# `git add` forms, (4) block-destructive, (5) protect-config on the shell side.
. "$(dirname "$0")/lib.sh"
nl=$'\n'
# deny <hook> <command> [cwd] / allow <hook> <command> [cwd]
deny()  { assert_eq 2 "$(run_hook "$1" "$(json_bash "$2" "${3:-$T}")")" "$1 blocks: $(printf '%s' "$2" | tr '\n' '~')"; }
allow() { assert_eq 0 "$(run_hook "$1" "$(json_bash "$2" "${3:-$T}")")" "$1 allows: $(printf '%s' "$2" | tr '\n' '~')"; }

echo "1. wrappers that run another command are looked through, for every guard"
for w in 'bash -c "%s"' 'sh -c "%s"' 'zsh -c "%s"' 'bash -lc "%s"' 'bash -e -o pipefail -c "%s"' 'env bash -c "%s"' \
         '/usr/bin/env bash -c "%s"' 'sudo sh -c "%s"' 'sudo -u bob bash -c "%s"' 'eval "%s"' 'env -S "%s"' \
         'bash -c "bash -c \\"%s\\""' 'echo "$(%s)"' 'echo `%s`' 'nice -n 5 %s' 'timeout 10 %s' 'xargs -0 -n1 %s' \
         'sudo -u bob %s' 'nohup %s' 'stdbuf -oL %s'; do
  # shellcheck disable=SC2059
  deny block-git-add-all "$(printf "$w" 'git add -A')"
  # shellcheck disable=SC2059
  deny block-no-verify "$(printf "$w" 'git commit --no-verify -m x')"
  # shellcheck disable=SC2059
  deny block-destructive "$(printf "$w" 'git push --force')"
  # shellcheck disable=SC2059
  deny block-stash-pop "$(printf "$w" 'git stash pop')"
  # shellcheck disable=SC2059
  deny block-pkill-pattern "$(printf "$w" 'pkill -f node')"
done
deny block-git-add-all "bash <<'EOF'${nl}git add -A${nl}EOF"
deny block-git-add-all "sh -s <<EOF${nl}echo hi${nl}git add .${nl}EOF"
deny block-git-add-all "ls | xargs git add -A"
allow block-git-add-all "cat <<'EOF' > notes.md${nl}git add -A${nl}EOF"
allow block-git-add-all "git commit -F - <<'EOF'${nl}don't run git add -A${nl}EOF"
allow block-git-add-all 'echo '"'"'$(git add -A)'"'"''
allow block-git-add-all 'bash -c "git add src/a.ts"'
allow block-git-add-all 'bash deploy.sh'
allow block-no-verify "git commit -m \"\$(cat <<'EOF'${nl}fix: don't use --no-verify${nl}EOF${nl})\""
allow block-destructive 'echo "git push --force"'
# the usual way an agent writes a commit or PR body: a quoted heredoc inside "$(...)", with quotes, `)` and backticks
# in the text. None of it is a command.
body="\"\$(cat <<'EOF'${nl}fix: don't say \"hi\"${nl}1) blocks \`git push --force\` and \`rm -rf /\`${nl}EOF${nl})\""
allow block-destructive "git commit -m $body"
allow block-destructive "gh pr create --title x --body $body"
allow block-git-add-all "git commit -m $body"
allow protect-config "gh pr create --title kit --body $body"
deny block-destructive "git commit -m \"\$(git push -f)\""
deny block-destructive "echo \"a \$(echo \"\$(git push -f)\")\""

echo "2. block-no-verify: abbreviations, hooksPath, hook-manager switches"
for c in 'git commit --no-veri -m x' 'git commit --no-verif -m x' 'git push --no-ver' 'git am --no-v' 'git merge --no-verify x' \
         'git commit --no-verify=1' 'git commit -nam x' 'git -c Core.HooksPath=/dev/null commit -m x' 'git -c core.hooksPath commit -m x' \
         'git --config-env=core.hooksPath=X commit -m x' 'git --config-env core.hooksPath=X push' \
         'git config core.hooksPath /dev/null' 'git config --local core.hooksPath .nohooks' 'git config --unset core.hooksPath' \
         'git config set core.hooksPath x' 'git config unset core.hooksPath' 'git config --remove-section core' \
         'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/x git commit -m x' \
         'HUSKY=0 git commit -m x' 'HUSKY=0 git push' 'env HUSKY=0 git commit -m x' 'HUSKY_SKIP_HOOKS=1 git commit -m x' \
         'SKIP=eslint,prettier git commit -m x' 'export SKIP=eslint; git commit -m x' 'LEFTHOOK=0 git push' \
         'LEFTHOOK_EXCLUDE=lint git commit -m x' 'bash -c "HUSKY=0 git commit -m x"'; do
  deny block-no-verify "$c"
done
for c in 'git commit --no- -m x' 'git commit -uno -m x' 'git commit -mfix-n' 'git config --get core.hooksPath' 'git config core.hooksPath' \
         'git config core.editor vim' 'HUSKY=0 npm ci' 'SKIP=1 npm test' 'HUSKY=1 git commit -m x' 'git push -n' \
         'git commit -m "HUSKY=0 is not set"' 'git log --no-walk'; do
  allow block-no-verify "$c"
done

echo "3. block-git-add-all: whole-tree pathspecs"
for c in 'git add :/' 'git add ./' 'git add :/*' "git add ':(top)'" 'git add ./*' 'git add ..' 'git add ../*' 'git add src/..' \
         'git add --al' 'git add --a' 'git add --no-ignore-removal' "git add ':!secret.env'" "git add -- ':(exclude)x'"; do
  deny block-git-add-all "$c"
done
for c in 'git add src/file.ts' 'git add ./src/file.ts' 'git add src/' 'git add -u' 'git commit -a -m x' 'git commit -am x' \
         "git add src ':!src/gen'" 'git add -p src/a.ts' 'git add -- -weird-name'; do
  allow block-git-add-all "$c"
done

echo "4. block-destructive"
repo="$(make_repo destr)"; mkdir -p "$repo/sub"
for c in 'git push --force' 'git push -f' 'git push -fu origin x' 'git push --forc origin x' 'git push origin +main' \
         'git push origin +HEAD:main' 'git push --mirror' 'git reset --hard' 'git reset --hard HEAD~3' 'git reset --h' \
         'git -C . reset --hard origin/main' 'git checkout -f main' 'git checkout --force main' 'git switch -f main' \
         'git switch --discard-changes main' 'git checkout -- .' 'git checkout .' 'git checkout HEAD -- .' 'git checkout :/' \
         'git restore .' 'git restore -W .' 'git restore -SW .' 'git restore --source=HEAD~2 :/' \
         'git clean -fdx' 'git clean -xdf' 'git clean -f -d' 'git clean --force -x' 'git clean -fX' 'git clean -ffd'; do
  deny block-destructive "$c" "$repo/sub"
done
for c in 'git push' 'git push --force-with-lease' 'git push --force-with-lease=main:abc origin main' 'git push --force-if-includes --force-with-lease' \
         'git push -u origin feat/x' 'git push -o ci.skip origin main' 'git push origin :old-branch' \
         'git reset --soft HEAD~1' 'git reset --mixed HEAD~1' 'git reset --keep HEAD~1' 'git reset HEAD -- src/a.ts' \
         'git checkout main' 'git checkout -b feat/y' 'git checkout -- src/a.ts' 'git switch -c feat/z' 'git restore src/a.ts' \
         'git restore --staged .' 'git restore -S .' 'git clean -f' 'git clean -n -d' 'git clean -ndx' 'git clean -fd --dry-run' \
         'git commit -m "git reset --hard was a mistake"'; do
  allow block-destructive "$c" "$repo/sub"
done
for c in 'rm -rf /' 'rm -fr /' 'rm -r -f /' 'rm -Rf /*' 'rm --recursive --force /' 'rm -rf --no-preserve-root /' 'sudo rm -rf /' \
         'rm -rf ~' 'rm -rf ~/' 'rm -rf ~/*' 'rm -rf $HOME' 'rm -rf "${HOME}"' 'rm -rf $HOME/..' \
         'rm -rf .' 'rm -rf ./' 'rm -rf ..' 'rm -rf ../' 'rm -rf *' 'rm -rf ./*' 'rm -rf .*' "rm -rf $repo" "rm -rf $repo/.git" \
         'rm -rf ../.git' "rm -rf $KIT_PROJECTS_DIR" 'rm -rf "$UNSET_KIT_TEST_VAR/"' 'rm -rf "$UNSET_KIT_TEST_VAR"/*' \
         'D=..; rm -rf $D' 'export D=/; rm -rf "$D"' 'cd / && rm -rf tmp' 'find . | xargs rm -rf /' 'sh -c "rm -rf ~"' \
         'rm -rf /usr' 'rm -rf /etc/' 'rm -rf /tmp' 'cd / && rm -rf usr' 'cd /tmp && rm -rf ..' \
         "cd / && rm -rf $repo/sub" "cd /tmp && rm -rf $repo"; do
  deny block-destructive "$c" "$repo/sub"
done
for c in 'rm -rf ./node_modules' 'rm -rf node_modules' 'rm -rf node_modules/*' 'rm -rf build dist' 'rm -rf /tmp/kit-scratch-x' \
         'rm -f .' 'rm -rf ./sub2' 'rm -rf "$UNSET_KIT_TEST_VAR/build"' 'rm -rf ~/.cache/some-tool' 'rm -- -weird' 'rm -rf -- -weird'; do
  allow block-destructive "$c" "$repo/sub"
done
export KIT_DISABLED_HOOKS=block-destructive
allow block-destructive 'git push --force'
unset KIT_DISABLED_HOOKS

echo "5. protect-config: gate configs on the shell side, and variables"
W="$T/gate"; mkdir -p "$W/.husky" "$W/.git/hooks" "$W/dist" "$W/pkg" "$HOME/.claude/kit"
echo '{}' > "$W/tsconfig.json"; echo '{}' > "$W/.eslintrc.json"; echo x > "$W/.husky/pre-commit"; echo x > "$W/.git/hooks/pre-push"
: > "$W/.gitignore"; echo '{}' > "$W/biome.json"; echo '{}' > "$W/pkg/tsconfig.json"; : > "$HOME/.claude/settings.json"
for c in "sed -i 's/\"strict\": true/\"strict\": false/' tsconfig.json" "sed -i.bak 's/x/y/' .eslintrc.json" "perl -pi -e 's/x/y/' biome.json" \
         'echo {} > tsconfig.json' 'echo x >> .gitignore' 'cat /tmp/x >| .eslintrc.json' 'tee tsconfig.json < /dev/null' 'tee -a .gitignore' \
         'cp /tmp/loose.json tsconfig.json' 'cp /tmp/x/tsconfig.json .' 'ln -sf /dev/null .eslintrc.json' 'mv tsconfig.json tsconfig.off' \
         'mv /tmp/loose.json biome.json' 'rm .eslintrc.json' 'rm -f pkg/tsconfig.json' 'rm -rf .husky' 'rm .husky/pre-commit' \
         'chmod -x .husky/pre-commit' 'echo exit 0 > .husky/pre-commit' 'echo > .git/hooks/pre-push' 'truncate -s 0 tsconfig.json' \
         'dd if=/dev/null of=tsconfig.json' 'find . -name tsconfig.json -delete' "find . -name 'tsconfig*' -delete" \
         'find .husky -type f -delete' "find . -name '.eslintrc*' -exec rm {} +" 'git rm .eslintrc.json' 'git mv biome.json biome.off' \
         'bash -c "echo {} > tsconfig.json"' 'D=.husky; rm -rf $D' 'F=tsconfig.json; echo {} > "$F"' 'chmod 644 .husky/pre-commit' \
         'chmod a-x .git/hooks/pre-push' "find . -name '.eslintrc*' -exec sed -i 's/x/y/' {} +" 'find ~ -delete' \
         'find ~ -name kit.conf -delete' "find ~/.claude -name 'settings*' -delete" 'find ~/.claude/kit -type f -delete'; do
  deny protect-config "$c" "$W"
done
for c in 'D=~/.claude; echo x > $D/settings.json' 'D=$HOME/.claude; tee $D/settings.json' 'export K=~/.claude/kit; cp x $K/' \
         'D=~/.claude; E=$D/kit; echo x > ${E}/kit.conf' 'C=.claude; echo {} > $C/settings.local.json'; do
  deny protect-config "$c" "$W"
done
for c in 'cat tsconfig.json' 'sed -n 1,5p tsconfig.json' 'cp tsconfig.json /tmp/tsconfig.backup.json' 'echo {} > tsconfig.build.json' \
         'echo x > .husky/pre-push' 'touch tsconfig.json' 'find dist -name "*.js" -delete' 'find . -name "*.log" -delete' 'rm -rf dist' \
         'D=dist; rm -rf $D' 'D=/tmp; echo x > $D/settings.json' 'grep strict tsconfig.json > /tmp/out.txt' 'git rm src/old.ts' \
         'chmod +x .husky/pre-commit' 'chmod 755 .husky/pre-commit' 'git rm --cached .eslintrc.json' \
         "find . -name '*.json' -exec grep -l strict {} +" "find ~ -name '*.tmp' -delete" 'find . -name "*.orig" -exec rm {} +'; do
  allow protect-config "$c" "$W"
done
assert_eq 2 "$(run_hook protect-config "$(json_write Edit "$W/.husky/pre-commit")")" "Edit blocks an existing .husky hook"
assert_eq 2 "$(run_hook protect-config "$(json_write Write "$W/.git/hooks/pre-push")")" "Write blocks an existing .git/hooks hook"
assert_eq 0 "$(run_hook protect-config "$(json_write Write "$W/.husky/commit-msg")")" "Write allows CREATING a new husky hook"

finish
