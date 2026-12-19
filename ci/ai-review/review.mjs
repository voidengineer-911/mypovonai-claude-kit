// Consumes headless `claude -p --output-format json` output, parses the strict finding contract, posts a review with
// inline comments to the PR, then decides the gate:
//   - no criticals  -> exit 0 (and `passed=true` to GITHUB_OUTPUT)
//   - criticals     -> exit 1 (blocked for a human). This script is REVIEW-ONLY: it never pushes a fix.
// Infra/parse/network problems: FAIL_CLOSED=true (the workflow default) exits 1, so an unreviewed risky change can never
// be labelled ai-review-passed; FAIL_CLOSED=false lets the PR through (advisory use).
import { readFileSync, appendFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// the job's own RUNNER_TEMP, never a fixed /tmp path: runners may share a host, and a fixed path lets one PR read another's verdict
const SCRATCH = process.env.RUNNER_TEMP || tmpdir();
const {
  GITHUB_TOKEN,
  GITHUB_REPOSITORY, // owner/repo
  PR_NUMBER,
  HEAD_SHA,
  CLAUDE_OUTPUT = join(SCRATCH, 'claude-out.json'),
  GITHUB_OUTPUT,
  FAIL_CLOSED = 'true',
  GITHUB_API_URL = 'https://api.github.com',
} = process.env;

const failClosed = FAIL_CLOSED !== 'false';
function infraExit(msg) {
  console.error(`${msg} (${failClosed ? 'fail-closed: blocking' : 'fail-open: skipping'}).`);
  process.exit(failClosed ? 1 : 0);
}

if (!GITHUB_TOKEN) infraExit('GITHUB_TOKEN not set');
const repoParts = (GITHUB_REPOSITORY || '').split('/');
if (repoParts.length !== 2) infraExit('GITHUB_REPOSITORY missing/malformed');
const [owner, repo] = repoParts;

// 1. the model's text out of the CLI JSON envelope (.result)
let modelText;
try {
  const envelope = JSON.parse(readFileSync(CLAUDE_OUTPUT, 'utf8'));
  modelText = typeof envelope === 'string' ? envelope : envelope.result;
} catch (e) {
  infraExit(`Could not read Claude CLI output: ${e.message}`);
}
if (!modelText) infraExit('Empty model result');

// 2. the finding contract (tolerate code fences and surrounding prose)
function extractJson(s) {
  const fenced = s.match(/```(?:json)?\s*([\s\S]*?)```/i);
  const candidate = fenced ? fenced[1] : s;
  return candidate.slice(candidate.indexOf('{'), candidate.lastIndexOf('}') + 1);
}
let result;
try {
  result = JSON.parse(extractJson(modelText));
} catch {
  console.error('Model output:\n', modelText);
  infraExit('Model did not return valid JSON');
}
if (!result || !Array.isArray(result.findings)) infraExit('Model JSON has no findings array');
const findings = result.findings;
if (findings.some((f) => !f || typeof f !== 'object' || typeof f.severity !== 'string')) {
  infraExit('Model JSON contains an invalid finding');
}
const KNOWN = ['critical', 'warning', 'info'];
// a severity the contract does not define cannot be trusted as harmless: under fail-closed it counts as critical
const isCritical = (f) => f.severity === 'critical' || (failClosed && !KNOWN.includes(f.severity));
const critical = findings.filter(isCritical);

// 3. post the review
async function gh(method, path, body) {
  const r = await fetch(`${GITHUB_API_URL}${path}`, {
    method,
    headers: { Authorization: `Bearer ${GITHUB_TOKEN}`, Accept: 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28' },
    body: body ? JSON.stringify(body) : undefined,
  });
  if (!r.ok) console.error(`gh ${method} ${path} -> ${r.status}`, await r.text());
  return r;
}
const SEV = { critical: '[critical]', warning: '[warning]', info: '[info]' };
const comments = findings
  .filter((f) => f.file && f.line)
  .map((f) => ({ path: f.file, line: f.line, side: 'RIGHT', body: `${SEV[f.severity] || ''} **${String(f.severity).toUpperCase()} - ${f.category}** (AI review)\n\n${f.comment}` }));
const list = findings
  .map((f) => `- ${SEV[f.severity] || ''} **${String(f.severity).toUpperCase()}** \`${f.file || '?'}:${f.line || '?'}\` (${f.category}) - ${f.comment}`)
  .join('\n');
const summary =
  `### AI review\n\n${result.summary || ''}\n\n` +
  `- critical: ${critical.length}\n` +
  `- warning: ${findings.filter((f) => f.severity === 'warning').length}\n` +
  `- info: ${findings.filter((f) => f.severity === 'info').length}\n\n` +
  (critical.length ? '**Blocked until the critical findings are resolved or a human explicitly waives them.**' : 'No critical findings. Warnings and info are advisory only.');
let posted = false;
try {
  const rv = await gh('POST', `/repos/${owner}/${repo}/pulls/${PR_NUMBER}/reviews`, { commit_id: HEAD_SHA, event: 'COMMENT', body: summary, comments });
  posted = rv.ok;
  if (!rv.ok) {
    const fallback = await gh('POST', `/repos/${owner}/${repo}/issues/${PR_NUMBER}/comments`, {
      body: summary + (list ? `\n\n_(inline anchoring failed; findings below)_\n\n${list}` : ''),
    });
    posted = fallback.ok;
    // gh() only logs a non-ok response, it never throws: if this fallback ALSO fails, the findings (including criticals
    // about to block this PR) are unreported anywhere a human would look
    if (!fallback.ok) console.error(`::error::ai-review could not post its findings to the PR (review HTTP ${rv.status}, fallback comment HTTP ${fallback.status}). ${critical.length} critical finding(s) are unreported; only this job's log carries them.`);
  }
} catch (e) {
  console.error('GitHub API call failed (findings may be unposted):', e.message);
}

// 4. gate
if (!posted && critical.length === 0) infraExit('Could not publish the review to GitHub');
if (critical.length === 0) {
  console.log('AI review passed (no critical findings).');
  if (GITHUB_OUTPUT) appendFileSync(GITHUB_OUTPUT, 'passed=true\n');
  process.exit(0);
}
console.error(`${critical.length} critical finding(s): blocking.`);
process.exit(1);
