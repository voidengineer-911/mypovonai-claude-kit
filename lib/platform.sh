# shellcheck shell=bash
# lib/platform.sh - the few places where macOS, Linux and Git Bash on Windows differ.
#
#   kit_is_windows          0 under Git Bash / MSYS / Cygwin (or when KIT_FAKE_WINDOWS=1, for tests)
#   kit_fs_name <path>      the filesystem name of the volume holding <path>: APFS, ReFS, NTFS, btrfs, xfs, ext4, ...
#                           (empty when it cannot be read; never an error)
#   kit_clone_note <path>   one sentence on what a dependency "clone" will really be on that volume
#
# Windows notes: native Windows runs the kit through Git Bash (bash, git and python come with Git for Windows /
# python.org). A Dev Drive (ReFS) copies on the SAME volume are block-cloned by Windows 11 24H2 and later (CopyFile),
# so `cp -R` costs almost no disk there; on NTFS it is a full copy. WSL2 is simply the Linux path.
kit_is_windows() {
  [ "${KIT_FAKE_WINDOWS:-0}" = 1 ] && return 0
  case "${OSTYPE:-}" in msys*|cygwin*|win32*) return 0 ;; esac
  return 1
}

kit_fs_name() {
  local p="${1:-.}" out="" drive
  if kit_is_windows; then
    drive="$(cd "$p" 2>/dev/null && pwd -W 2>/dev/null | cut -c1)"
    [ -n "$drive" ] || { [ "${KIT_FAKE_WINDOWS:-0}" = 1 ] && drive=C; }   # tests: no `pwd -W` off Windows
    if [ -n "$drive" ] && command -v powershell >/dev/null 2>&1; then
      out="$(powershell -NoProfile -NonInteractive -Command "(Get-Volume -DriveLetter '$drive' -ErrorAction SilentlyContinue).FileSystem" 2>/dev/null | tr -d '\r\n ')"
    fi
  elif [ "$(uname -s)" = Darwin ]; then
    out="$(diskutil info "$p" 2>/dev/null | awk -F: '/Type \(Bundle\)/ {gsub(/ /, "", $2); print toupper($2)}')"
  else
    out="$(stat -f -c %T "$p" 2>/dev/null)"
  fi
  printf '%s' "$out"
}

kit_clone_note() {
  local fs; fs="$(kit_fs_name "${1:-.}")"
  if kit_is_windows; then
    case "$fs" in
      ReFS|refs) printf 'Windows ReFS volume (Dev Drive): copies on the same volume are block-cloned by Windows 11 24H2+, so the disk cost is near zero' ;;
      NTFS|ntfs) printf 'Windows NTFS volume: full copies (install time is saved, disk is not). Put the worktrees and the cache on a Dev Drive (ReFS) for near-free clones' ;;
      *)         printf 'Windows (filesystem unknown): full copies unless the volume is a Dev Drive (ReFS) on Windows 11 24H2+' ;;
    esac
  else
    printf 'filesystem %s' "${fs:-unknown}"
  fi
}
