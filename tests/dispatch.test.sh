#!/usr/bin/env bash
# kit dispatcher: bin/kit-<name> is a command, `kit help` lists it, names cannot escape bin/.
. "$(dirname "$0")/lib.sh"
mkdir -p "$T/k"; cp -R "$ROOT/bin" "$ROOT/lib" "$T/k/"
printf '#!/usr/bin/env bash\n# kit-summary: says hello (test pack)\necho "hello $*"\nexit 7\n' > "$T/k/bin/kit-hello"
printf '#!/usr/bin/env bash\necho evil\n' > "$T/evil"
K="$T/k/bin/kit"

echo "dispatch"
assert_eq "hello a b" "$(bash "$K" hello a b)" "kit hello runs bin/kit-hello with its arguments"
assert_exit 7 "the command's exit code is kit's exit code" bash "$K" hello
assert_contains "$(bash "$K" help)" "kit hello" "kit help lists a pack command"
assert_contains "$(bash "$K" help)" "says hello (test pack)" "kit help shows its kit-summary line"
assert_contains "$(bash "$K" help)" "kit doctor" "kit help still lists the builtins"
assert_exit 2 "an unknown command exits 2" bash "$K" nosuchcommand
assert_exit 2 "a name with a slash cannot escape bin/" bash "$K" ../../evil
assert_exit 2 "a name with a dot cannot escape bin/" bash "$K" ..
assert_exit 2 "an uppercase/odd name is not dispatched" bash "$K" 'Hello'
echo "builtins win over a same-named pack file"
printf '#!/usr/bin/env bash\necho shadowed\n' > "$T/k/bin/kit-doctor"
assert_contains "$(bash "$K" doctor --quiet 2>&1; true)" "" "kit doctor still runs the builtin"
case "$(bash "$K" doctor 2>&1 | head -1)" in "kit doctor"*) ok "builtin doctor ran, not kit-doctor" ;; *) bad "builtin doctor was shadowed" ;; esac
finish
