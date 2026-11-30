# Supply chain

## kit fleet-dep-audit

```bash
kit fleet-dep-audit --dirs ~/projects/a,~/projects/b [--level high] [--fix-paths] [--dry-run]
```

Audits every lockfile under the directories with the package manager's own audit on production dependencies (`npm audit --omit=dev`, `pnpm audit --prod`, `yarn npm audit` / `yarn audit`, `bun audit`); nothing is installed. The same advisory in several lockfiles is flagged FLEET-WIDE (fix once, propagate). An unstated severity counts as a hit (`unknown` is never rendered as zero). **A sweep that audited nothing is never clean**: no lockfiles found, or every audit failing, is exit 2.

`--fix-paths` looks up the patched version on osv.dev for each npm hit and prints an `overrides` patch (transitive), a version bump (direct), or `needs-human` (semver-major, no patched version, OSV unreachable). It prints; it edits nothing. Override the audit commands with `KIT_AUDIT_NPM` / `_PNPM` / `_YARN` / `_BUN`, the OSV endpoint with `KIT_OSV_BASE`, or point `KIT_OSV_FIXTURE_DIR` at `<ID>.json` files to work offline. Exit: 0 clean | 1 findings | 2 sweep failed | 64 usage.

## kit scan-lockfile

```bash
kit scan-lockfile <repo-dir> <out-file> [--file package-lock.json]
```

Writes the lockfile of origin's default branch (what is deployed) instead of a stale local checkout's, which would report advisories fixed weeks ago. Prints `ref=origin/main behind=2 dirty=0`. Degrades to the working copy and says `ref=worktree` when git cannot help.

## kit check-provenance

```bash
kit check-provenance --init            # write VENDOR-PROVENANCE.md (a template that fails until you fill it in)
kit check-provenance --repo . [--scope vendor/lib]
```

For a repo that carries code from elsewhere. Checks that every manifest row has a 40-hex upstream commit (a tag moves, so it is not provenance) and that no scrub-list pattern appears in the tracked tree. The manifest and the scrub list are the two tables in the file itself. An empty manifest or scrub list is a finding.
