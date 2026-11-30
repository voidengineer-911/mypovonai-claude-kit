#!/usr/bin/env node
// A diff over 400 KB is never reviewed by the bot (a partial review would pass what it never read), but a maintainer's
// independent review stamp may stand in for it: a commit status `kit/review` = success on the PR head SHA, created by an
// account you list in AI_REVIEW_STAMP_CREATORS (comma separated). Decision only: reads commit statuses (data fetched by
// the base-branch workflow with its own token); executes nothing from the PR.
// Fail closed: no creators configured, no stamp, a stamp by anyone else, or a newer non-success stamp = refuse.
import { pathToFileURL } from 'node:url';

export const STAMP_CONTEXTS = ['kit/review'];

/** statuses: array from GET /repos/{r}/commits/{sha}/statuses. Returns { pass, reason } */
export function decide(statuses, allowed = []) {
  const allow = new Set(allowed.map((s) => s.toLowerCase()));
  if (allow.size === 0) return { pass: false, reason: 'no stamp creators configured (set AI_REVIEW_STAMP_CREATORS)' };
  const stamps = (Array.isArray(statuses) ? statuses : [])
    .filter((s) => s && STAMP_CONTEXTS.includes(s.context) && allow.has(String(s.creator?.login ?? '').toLowerCase()))
    .sort((a, b) => Date.parse(b.created_at) - Date.parse(a.created_at) || Number(b.id ?? 0) - Number(a.id ?? 0));
  const newest = stamps[0];
  if (!newest) return { pass: false, reason: 'no review stamp by an allowed account on this head' };
  if (newest.state !== 'success') return { pass: false, reason: `newest stamp ${newest.context} is ${newest.state}` };
  return { pass: true, reason: `size-refused; reviewed by stamp ${newest.context} @${newest.created_at}` };
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const chunks = [];
  for await (const c of process.stdin) chunks.push(c);
  let statuses = [];
  try { statuses = JSON.parse(Buffer.concat(chunks).toString() || '[]'); } catch { /* fail closed below */ }
  const allowed = (process.env.AI_REVIEW_STAMP_CREATORS || '').split(',').map((s) => s.trim()).filter(Boolean);
  const r = decide(statuses, allowed);
  console.log(r.reason);
  process.exit(r.pass ? 0 : 1);
}
