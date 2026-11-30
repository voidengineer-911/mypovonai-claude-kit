#!/usr/bin/env bash
# uninstall.sh - reverse install.sh.
#
#   ./uninstall.sh [--purge]
#
# Removes the kit's hook entries from settings.json (a backup is taken first; every other entry is kept), the skill
# links that point into the kit, and ~/.claude/kit/{bin,lib,hooks,skills}. Your kit.conf and the state directory are
# kept unless you pass --purge. Honours $HOME.
set -euo pipefail

CLAUDE_DIR="$HOME/.claude"
DEST="$CLAUDE_DIR/kit"
SETTINGS="$CLAUDE_DIR/settings.json"
PURGE=0
case "${1:-}" in
  --purge) PURGE=1 ;;
  -h|--help) sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
  "") ;;
  *) echo "uninstall.sh: unknown argument '$1' (try --help)" >&2; exit 2 ;;
esac

if [ -f "$SETTINGS" ]; then
  bak="$SETTINGS.kit-backup-$(date +%Y%m%d-%H%M%S)"
  cp -p "$SETTINGS" "$bak"
  echo "backup: $bak"
  python3 -I - "$SETTINGS" "$DEST" <<'PY'
import json, os, shlex, sys

settings, dest = sys.argv[1], sys.argv[2]
settings = os.path.realpath(settings)   # a symlinked settings.json stays a symlink: we edit its target
dest = dest.replace("\\", "/")
try:
    with open(settings, encoding="utf-8") as f:
        data = json.load(f)
except Exception as e:
    sys.exit("uninstall.sh: %s is not valid JSON (%s); nothing was changed" % (settings, e))
hooks = data.get("hooks") if isinstance(data, dict) else None
removed = 0
if isinstance(hooks, dict):
    hooks_dir = dest + "/hooks/"

    def is_ours(cmd):
        try:
            t = shlex.split(cmd)
        except ValueError:
            return False
        return len(t) == 2 and t[0] == "bash" and t[1].replace("\\", "/").startswith(hooks_dir)

    for event in list(hooks):
        groups = hooks[event]
        if not isinstance(groups, list):
            continue
        emptied = []
        for g in groups:
            if not isinstance(g, dict) or not isinstance(g.get("hooks"), list):
                continue
            had = len(g["hooks"])
            keep = []
            for h in g["hooks"]:
                c = h.get("command", "") if isinstance(h, dict) else ""
                if isinstance(c, str) and is_ours(c):
                    removed += 1
                else:
                    keep.append(h)
            g["hooks"] = keep
            if had and not keep:
                emptied.append(id(g))   # only a group WE emptied is dropped; a user's own empty group stays
        hooks[event] = [g for g in groups if not (isinstance(g, dict) and g.get("hooks") == [] and ("matcher" in g or id(g) in emptied))]
        if hooks[event] == []:
            del hooks[event]
    if hooks == {}:
        del data["hooks"]
mode = os.stat(settings).st_mode & 0o7777
tmp = settings + ".kit-tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
os.chmod(tmp, mode)
os.replace(tmp, settings)
print("hook entries removed: %d" % removed)
PY
fi

for link in "$CLAUDE_DIR"/skills/*; do
  if [ -d "$link" ] && [ ! -L "$link" ] && [ -f "$link/.kit-copy" ]; then rm -rf "$link"; echo "removed skill copy: $(basename "$link")"; continue; fi
  [ -L "$link" ] || continue
  case "$(readlink "$link")" in "$DEST"/skills/*) rm -f "$link"; echo "unlinked skill: $(basename "$link")" ;; esac
done
for d in bin lib hooks skills; do rm -rf "${DEST:?}/$d"; done
if [ "$PURGE" = 1 ]; then rm -rf "$DEST"; echo "purged $DEST"; else echo "kept $DEST/kit.conf and $DEST/state (use --purge to remove)"; fi
echo "done. Restart Claude Code so it reloads settings.json."
