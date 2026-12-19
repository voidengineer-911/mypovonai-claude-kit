"""Filesystem paths for the destructive-operations guard, including Git Bash mounts."""

import functools
import ntpath
import os
import posixpath
import re
import shutil
import subprocess


@functools.lru_cache(maxsize=128)
def _native_msys_path(path):
    """Ask Git Bash for the real mount when its converter is available."""
    converter = shutil.which("cygpath")
    if converter:
        try:
            converted = subprocess.run(
                [converter, "-am", "--", path], capture_output=True, text=True,
                check=True, timeout=2,
            ).stdout.strip()
            if converted and ntpath.isabs(converted) and ntpath.splitdrive(converted)[0]:
                return converted
        except (OSError, subprocess.SubprocessError):
            pass
    return ""


class GuardPaths:
    def __init__(self, cwd, shell_home, *, path_module=os.path, convert=None):
        self.path = path_module
        self.windows = path_module is ntpath
        self.convert = (
            (convert if convert is not None else _native_msys_path)
            if self.windows else lambda _: ""
        )
        self.shell_root = self.path.normpath(
            (self.convert("/") or self.path.splitdrive(os.getcwd())[0] + "\\")
            if self.windows else "/"
        )
        self.home = self.path.expanduser("~")
        self.home = self.canonical(self.resolve(os.getcwd(), shell_home))
        self.start = self.canonical(self.resolve(os.getcwd(), cwd))

    def resolve(self, base, path):
        if path == "~" or path.startswith("~/"):
            path = self.home + path[1:]
        elif path.startswith("~"):
            path = self.path.expanduser(path)
        if self.windows and path.startswith("/") and not path.startswith("//"):
            # /c/foo and C:/foo are the same native drive path. Other absolute
            # POSIX paths are mounted by Git Bash, not relative to the current drive.
            drive = re.fullmatch(r"/([A-Za-z])(/.*)?", path)
            if drive:
                path = drive[1].upper() + ":" + (drive[2] or "/")
            else:
                path = self.convert(path) or self.path.join(self.shell_root, path.lstrip("/"))
        return self.path.normpath(path if self.path.isabs(path) else self.path.join(base, path))

    def canonical(self, path):
        return self.path.realpath(path)

    def key(self, path):
        return self.path.normcase(self.path.normpath(path))

    def contains(self, outer, inner):
        outer, inner = self.key(outer), self.key(inner)
        try:
            return self.path.commonpath((outer, inner)) == outer
        except ValueError:  # Different Windows drives, or incomparable path forms.
            return False

    def root(self, path):
        key = self.key(path)
        return key == self.key(self.shell_root) or self.path.dirname(key) == key

    def top_level(self, path, shell_path=""):
        # A POSIX mount can point outside the Git Bash install root (e.g. /tmp).
        if self.windows and shell_path.startswith("/") and not shell_path.startswith("//"):
            if posixpath.dirname(posixpath.normpath(shell_path)) == "/":
                return True
        parent = self.path.dirname(path)
        # macOS symlink targets for several system roots live under /private.
        return self.root(parent) or (not self.windows and parent == "/private")
