# Windows

**Native Windows runs the kit through Git Bash** (comes with Git for Windows) plus Python 3. Hooks are bash scripts that Claude Code starts with `bash`; `kit` is a bash script. CI runs the whole suite on `windows-latest`.

```bash
# in Git Bash
git clone https://github.com/voidengineer-911/mypovonai-claude-kit && cd mypovonai-claude-kit
./install.sh
export PATH="$HOME/.claude/kit/bin:$PATH"
kit doctor
```

What differs from macOS and Linux:

- **python3.** Git Bash often has only `python` or the `py` launcher, or a Microsoft Store stub named `python3` that exits 9009. The kit detects a `python3` that does not run and points it at `python` / `py` for its own scripts.
- **Skills are copied, not symlinked.** `ln -s` in Git Bash needs developer mode and otherwise makes a copy or a shortcut. The installer copies each skill and leaves a `.kit-copy` marker; re-install refreshes the copies, uninstall removes only marked ones.
- **Dependency clones.** `wt-deps.sh` clones with `cp -c` on macOS (APFS) and `cp --reflink` on Linux (btrfs, xfs, zfs). On Windows it uses `cp -R`: on a **Dev Drive (ReFS)**, copies on the same volume are block-cloned by Windows 11 24H2 and later, so they cost almost no disk; on NTFS they are full copies (install time is saved, disk is not). Put the worktrees and `KIT_DEPS_CACHE` on the same Dev Drive for near-free clones. The kit reads the volume's filesystem (`Get-Volume`) and says which case applies. This could not be verified in CI (no Dev Drive there): the detection is tested with a stubbed `powershell`, the OS-level cloning is Microsoft's behaviour, documented here as such.
- **Process tools.** `pgrep`, `lsof` and `lockf` may be missing. Locks are directories, not `flock`; `kit hung-job-guard` kills only a recorded pid (and its children where `pgrep` exists).
- **Line endings.** `.gitattributes` sets LF; a CRLF shebang breaks bash.
- **WSL2** is simply the Linux path: install inside the distro and follow the main README.

Tests that need APFS, reflink, `lockf`, or a shell-script `gh` stub exec'd by node are skipped on Windows with a printed reason.
