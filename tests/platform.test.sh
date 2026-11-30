#!/usr/bin/env bash
# Phase 9: Windows (Git Bash) support helpers. What needs a real Windows, APFS or ReFS volume is skipped with a reason.
. "$(dirname "$0")/lib.sh"
. "$ROOT/lib/platform.sh"

echo "kit_is_windows"
if is_windows; then ok "running under Git Bash / MSYS: kit_is_windows should be true"; kit_is_windows && ok "kit_is_windows is true here" || bad "kit_is_windows false on Windows"
else kit_is_windows && bad "kit_is_windows true on a non-Windows OS" || ok "kit_is_windows is false here"; fi
KIT_FAKE_WINDOWS=1 kit_is_windows && ok "KIT_FAKE_WINDOWS=1 selects the Windows branch (for tests)" || bad "fake windows not honoured"

echo "clone note (powershell is a stub: a real Dev Drive cannot be created in CI)"
mkdir -p "$T/ps"
for fs in ReFS NTFS; do
  printf '#!/bin/sh\necho %s\n' "$fs" > "$T/ps/powershell"; chmod +x "$T/ps/powershell"
  note="$(PATH="$T/ps:$PATH" KIT_FAKE_WINDOWS=1 bash -c ". '$ROOT/lib/platform.sh'; kit_clone_note '$T'")"
  case "$fs" in
    ReFS) assert_contains "$note" "block-cloned" "ReFS (Dev Drive): says copies are block-cloned" ;;
    NTFS) assert_contains "$note" "Dev Drive" "NTFS: says full copies and points at a Dev Drive" ;;
  esac
done
printf '#!/bin/sh\nexit 1\n' > "$T/ps/powershell"
assert_contains "$(PATH="$T/ps:$PATH" KIT_FAKE_WINDOWS=1 bash -c ". '$ROOT/lib/platform.sh'; kit_clone_note '$T'")" "unknown" "an unreadable filesystem degrades to an honest 'unknown', not an error"
assert_exit 0 "kit_fs_name never fails" bash -c ". '$ROOT/lib/platform.sh'; kit_fs_name /nonexistent-dir-xyz"
skip "real ReFS block-clone: needs a Windows 11 24H2 Dev Drive; not creatable in CI. Documented in docs/windows.md, detection tested above with a stub"

echo "python3 shim (Git Bash: python3 missing or a Store stub; native Python prints CRLF)"
if is_windows; then skip "the shim is exercised on the real Windows runner by the whole suite; this test fakes it with a stubbed PATH"; else
mkdir -p "$T/pyshim"
printf '#!/bin/sh\necho "Python was not found; run without arguments to install from the Microsoft Store" >&2\nexit 9009\n' > "$T/pyshim/python3"
printf '#!/bin/sh\n[ "$2" = "import sys" ] && exit 0\nprintf "a\\r\\nb\\r\\n"\nexit 3\n' > "$T/pyshim/python"
chmod +x "$T/pyshim/"*
out="$(PATH="$T/pyshim:/usr/bin:/bin" OSTYPE=msys bash -c ". '$ROOT/lib/kit-config.sh' && kit_config_load; python3 -c x; echo \"rc=\$?\"" 2>&1 | od -c | tr -d ' \n' | head -c 80)"
case "$out" in *'\r'*) bad "a CR survived the shim" ;; *) ok "a broken python3 stub falls back to python and every CR is dropped" ;; esac
assert_eq "a b rc=3" "$(PATH="$T/pyshim:/usr/bin:/bin" OSTYPE=msys bash -c ". '$ROOT/lib/kit-config.sh' && kit_config_load; python3 -c x | tr '\n' ' '; echo rc=\${PIPESTATUS[0]}" 2>&1)" "output is clean and the interpreter's exit status is kept"
assert_eq "a b" "$(PATH="$T/pyshim:/usr/bin:/bin" OSTYPE=msys bash -c ". '$ROOT/lib/kit-config.sh' && kit_config_load; bash -c \"python3 -c x | tr '\\n' ' ' | sed 's/ \$//'\"" 2>&1)" "and the shim reaches child bash processes"
fi

echo "skills are copied (not symlinked) where symlinks are unreliable"
HOME="$T/cp" KIT_COPY_SKILLS=1 bash "$ROOT/install.sh" >/dev/null 2>&1
assert_file "$T/cp/.claude/skills/blast-radius/.kit-copy" "a copied skill carries the marker"
[ -L "$T/cp/.claude/skills/blast-radius" ] && bad "the skill is a symlink" || ok "and is a real directory"
assert_file "$T/cp/.claude/skills/blast-radius/SKILL.md" "its content is there"
mkdir -p "$T/cp/.claude/skills/own-skill"; echo mine > "$T/cp/.claude/skills/own-skill/SKILL.md"
HOME="$T/cp" KIT_COPY_SKILLS=1 bash "$ROOT/install.sh" >/dev/null 2>&1
assert_file "$T/cp/.claude/skills/blast-radius/.kit-copy" "re-install refreshes the copies"
HOME="$T/cp" bash "$ROOT/uninstall.sh" >/dev/null 2>&1
assert_no_file "$T/cp/.claude/skills/blast-radius" "uninstall removes the kit's copies"
assert_file "$T/cp/.claude/skills/own-skill/SKILL.md" "and leaves a skill that is not the kit's"
assert_eq 0 "$(find "$T/cp/.claude/kit/bin" -maxdepth 1 -name 'kit-*' 2>/dev/null | wc -l | tr -d ' ')" "uninstall removed the kit-* commands"
HOME="$T/ins" bash "$ROOT/install.sh" >/dev/null 2>&1
assert_eq 0 "$(find "$T/ins/.claude/kit/bin" -name 'kit-*' ! -perm -u+x | wc -l | tr -d ' ')" "install keeps every kit-* command executable"
assert_file "$T/ins/.claude/kit/lib/templates/VENDOR-PROVENANCE.md" "templates are installed with lib/"
assert_exit 0 "an installed kit runs a pack command" bash "$T/ins/.claude/kit/bin/kit" help
finish
