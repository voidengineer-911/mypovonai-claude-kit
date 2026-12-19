#!/usr/bin/env node
// Run review unless the change is an explicitly allowlisted documentation path.
// Agent instructions, review prompts, and executable tests are never documentation-only.
// Unknown status, deleted files, and path names Git had to quote are reviewed.
// Input: `git diff --name-status --no-renames base...head` lines (`A\tpath`, `M\tpath`, `D\tpath`). A line with no status
// has an unknown status, which counts as modified (so an existing test is never exempt by omission).
// Prints the paths that need review. Empty output = an all-safe diff.
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const ROOT_DOC = /^(?:README|CHANGELOG|CONTRIBUTING)\.md$/;
const DOC_ASSET = /^docs\/[A-Za-z0-9_\/-]+\.(?:md|txt|png|jpe?g|gif|webp)$/i;

export function parse(line) {
  const m = /^([A-Z])\d*\t(.+)$/.exec(line.replace(/\r$/, ''));
  return m ? { status: m[1], path: m[2].trim() } : { status: '?', path: line.trim() };
}

/** An allowlist, not a general file-extension or test exemption. */
export function isSafe(path, status = '?') {
  const p = path.trim().replace(/^\.\//, '');
  return (status === 'A' || status === 'M') && (ROOT_DOC.test(p) || DOC_ASSET.test(p));
}

export const isRisky = (path, status = '?') => !isSafe(path, status);
/** @param {string[]} lines `STATUS\tpath` or bare paths */
export const riskyPaths = (lines) => lines.map(parse).filter((x) => x.path && !isSafe(x.path, x.status)).map((x) => x.path);

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const out = riskyPaths(readFileSync(0, 'utf8').split('\n'));
  if (out.length) process.stdout.write(out.join('\n') + '\n');
}
