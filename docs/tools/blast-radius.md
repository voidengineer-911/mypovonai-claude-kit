# blast-radius.sh

Read-only PR blast-radius report built on a [graphify](https://github.com/Graphify-Labs/graphify) code graph (`graphify-out/graph.json`; any graph with `nodes[{id, source_file}]` and `links[{source, target, relation}]` works).

```bash
blast-radius.sh <owner/repo> <pr-number>
blast-radius.sh <owner/repo> <base>..<head> [repo-root]     # local diff, for CI
```

It lists the changed files (`gh pr diff --name-only`, or `git diff` for a ref range), drops noise (lockfiles, `dist`, `node_modules`), then walks the graph backwards over `imports`, `imports_from`, `calls` and `references` edges to find every transitive dependent file. Output: changed count, dependent count, the most-coupled dependents, and a risk level (NONE, LOW, MEDIUM, HIGH, MAXIMUM). A change under one of `BLAST_MAX_PREFIXES` (default `packages/shared packages/database`) is always MAXIMUM.

The graph is found at `<repo-root>/graphify-out/graph.json`, then in the repo below `KIT_PROJECTS_DIR`, then in its task worktrees; `GRAPH_ROOT=<path to graph.json>` overrides. With no graph it prints how to create one and exits 0.

One alert goes through `kit_notify` (not for risk NONE); `DRY_RUN=1` prints it instead. Never mutates the repo. Pairs with the `blast-radius` skill, which covers the part a graph cannot see.
