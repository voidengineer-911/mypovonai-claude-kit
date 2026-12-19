#!/usr/bin/env bash
# Pure path-semantics regression test, including Windows without needing Windows.
. "$(dirname "$0")/lib.sh"
if python3 -I - "$ROOT/lib" <<'PY'
import ntpath, posixpath, sys
from unittest.mock import patch

sys.path.insert(0, sys.argv[1])
from guard_paths import GuardPaths

mounts = {
    "/": "C:/Program Files/Git",
    "/usr": "C:/Program Files/Git/usr",
    "/tmp": "D:/Scratch/cache",
}
# These fixture paths are synthetic: host mounts and symlinks must not change them.
with patch.object(ntpath, "realpath", ntpath.normpath):
    windows = GuardPaths(
        "/d/work/Project", "/c/Users/Ahmad",
        path_module=ntpath, convert=lambda path: mounts.get(path, ""),
    )
assert windows.key(windows.start) == windows.key(r"D:\work\Project")
assert windows.key(windows.home) == windows.key(r"C:\Users\Ahmad")
assert windows.key(windows.resolve(windows.start, "~/Documents")) == windows.key(r"C:\Users\Ahmad\Documents")
assert windows.resolve(windows.start, "/usr") == ntpath.normpath(mounts["/usr"])
assert windows.resolve(windows.start, "/tmp") == ntpath.normpath(mounts["/tmp"])
assert windows.root(windows.resolve(windows.start, "/"))
assert windows.root(windows.resolve(windows.start, "D:/"))
assert windows.top_level(windows.resolve(windows.start, "/tmp"), "/tmp")
assert windows.contains(r"d:\WORK", windows.start)
assert not windows.contains(r"D:\Wor", windows.start)
assert not windows.contains(r"C:\work", windows.start)
assert not windows.root(r"D:\work")
assert windows.resolve(windows.start, "notes/design.md") == r"D:\work\Project\notes\design.md"

with patch.object(posixpath, "realpath", posixpath.normpath):
    posix = GuardPaths("/srv/work", "/home/author", path_module=posixpath)
assert posix.resolve(posix.start, "~/Documents") == "/home/author/Documents"
assert posix.root("/") and posix.top_level("/private/tmp")
assert posix.contains("/srv", posix.start)
assert not posix.contains("/sr", posix.start)
PY
then
  ok "guard compares Windows and Git Bash paths in one namespace"
else
  bad "guard compares Windows and Git Bash paths in one namespace"
fi
finish
