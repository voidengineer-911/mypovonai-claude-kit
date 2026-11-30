# Vendor provenance

What came from where, and what must never cross the boundary. `kit check-provenance` reads the two tables below.

## Manifest

One row per vendored directory. The last column is the EXACT upstream commit (40 hex): a tag or branch moves, so it is
not provenance. Replace the placeholder row; the all-zero commit fails the check on purpose.

| Directory | Upstream repo | Upstream path | License | Local changes | Upstream commit |
|---|---|---|---|---|---|
| vendor/example | github.com/example/library | src/ | MIT | none | 0000000000000000000000000000000000000000 |

## Scrub list

Strings that must NOT appear anywhere in the tracked tree (case-insensitive substring match). Put each pattern in
backticks. Typical classes: the upstream owner's names, internal hostnames, client identifiers, secret prefixes.

| Class | Patterns |
|---|---|
| Upstream identity | `internal-codename`, `acme-corp` |
| Internal hosts | `corp.example.internal` |

## Divergence log

Every deliberate difference from upstream, newest first, so the next sync knows what to keep.

- (none yet)
