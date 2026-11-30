# wt-deps.sh

Dependencies for a git worktree by APFS copy-on-write clone instead of a fresh install.

```bash
wt-deps.sh [--check] [worktree-dir]     # default: the current directory
```

## How it works

Clones: macOS uses APFS `cp -c`; Linux uses `cp --reflink=always` where the filesystem supports it (btrfs, xfs with reflink, zfs 2.2+) and says so; without reflink it falls back to **full copies** and prints a note (install time is saved, disk is not). Lockfiles recognised: `package-lock.json`, `pnpm-lock.yaml`, `yarn.lock`, `bun.lock`, `bun.lockb`. A Python virtualenv is not cached: venvs embed absolute paths in their scripts, so a clone to another path would be broken.

The cache key is `sha256(lockfile + package.json + origin url)[:16]` plus the Node major version and CPU architecture. The cache entry is every `node_modules` directory of a real install (root and workspaces), stored under `KIT_DEPS_CACHE/<repo>/<key>/`.

- **Miss**: installs once in this worktree (`npm ci`, `pnpm install --frozen-lockfile` or `yarn install --frozen-lockfile`, chosen by the lockfile), snapshots it into the cache, prunes old keys (`WT_DEPS_KEEP`, default 2 per repo).
- **Hit**: `cp -cR` clones the cached trees into the worktree. A clone costs close to nothing until a file is written (about 0.2 GB vs about 2.3 GB for the author's monorepo).
- `node_modules` is never symlinked: tools resolve real paths and break.
- Non-APFS or cross-volume cache: falls back to a plain install, no cache.
- After an install or clone it regenerates a missing or stub Prisma client and builds workspace packages whose entry file is missing and git-ignored (`WT_DEPS_PRISMA_GENERATE=0` and `WT_DEPS_BUILD_WORKSPACES=0` disable these).

## Options

| | |
|---|---|
| `--check` | Install nothing. Exit 0 when a complete cache entry exists for this lockfile, else 1. Used by `block-worktree-install`. |
| `WT_DEPS_REPLACE=1` | Replace an existing non-empty `node_modules` with the clone. |
| `WT_DEPS_REFRESH=1` | Rebuild this key's cache entry from a fresh install. The supported way to replace a poisoned entry. |
| `WT_DEPS_KEEP=<n>` | Keys kept per repo. |
| `WT_DEPS_HOOK=1` | Hook mode, set by the automatic callers. See below. |

## Hook mode

The automatic callers (the `post-worktree-deps` hook) fire on repos nobody chose, so hook mode is deliberately narrow:

1. The origin must be a `github.com` URL owned by one of `KIT_TRUSTED_ORGS`, and the worktree must live under `KIT_PROJECTS_DIR` or `KIT_WORKTREE_DIR`. With the default empty list, hook mode does nothing.
2. It only clones an existing cache entry. On a miss it prints the manual command and exits 0; it never runs `npm`, `pnpm` or `yarn`, because those execute repo-controlled code (lifecycle scripts, `.npmrc`, registries).
3. It does not re-arm husky.

Running `wt-deps.sh <dir>` yourself is never gated by `KIT_TRUSTED_ORGS`.
