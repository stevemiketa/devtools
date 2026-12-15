// The Node side of Evaluation (see lib/evaluation.sh, which is its only
// caller): a thin layer over the skills package's JS API and SkillSpector's
// JSON reports, for bash. Run as an external command, it prints one fact per
// line, its fields separated by tabs; errors go to stderr, with exit status 1.
//
//   node evaluation.mjs fetch PREFIX SOURCE COMMIT
//
//     Fetch the GitHub owner/repo SOURCE once, pinned to the full commit SHA
//     COMMIT, with the skills package installed by npm in PREFIX
//     (resolveSource). The fetch lands in a fresh folder in TMPDIR, which the
//     caller must make, own and delete: a killed process leaves it behind,
//     as the package has no cleanup of its own. Prints
//
//       root    FOLDER     the fetch, an absolute path
//       skill   NAME PATH  each skill, by the skills CLI's own discovery
//                          rules; PATH is its folder, relative to FOLDER
//       listed             the end of the listing
//
//     then reads skill names from stdin, one per line, up to an empty line,
//     and Installs those from this same fetch (installSkills), into the
//     Skill store, for codex only (ADR-0001). It prints nothing more,
//     disposes of the fetch, and exits 0 when every one was Installed.
//
//     One process does both because installSkills accepts only a fetch that
//     resolveSource made in the same process: fetching again would Install
//     bytes that weren't Evaluated (ADR-0002). So it stays running while the
//     caller Evaluates the skills in FOLDER.
//
//   node evaluation.mjs report FILE
//
//     Read SkillSpector's JSON report FILE (`skillspector scan --format
//     json`). Prints
//
//       verdict  IS_COMPLETE STATUS SCORE RECOMMENDATION MAX_ISSUE_SEVERITY
//       finding  RULE SEVERITY FILE:LINE MATCHED   one per remaining finding,
//                                                  most severe first
//
//     straight from analysis_completeness and risk_assessment, and issues[]
//     (the findings a baseline Accepts aren't among them). It fails when
//     the report can't be read, or lacks any of these.

import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

// Anything printed has to fit on one line, as one field.
const oneField = /^[^\t\n\r]+$/;

function print(...fields) {
  for (const field of fields) {
    if (!oneField.test(String(field))) throw new Error(`can't print ${JSON.stringify(field)} as one field`);
  }
  process.stdout.write(`${fields.join('\t')}\n`);
}

// The lines on stdin up to the first empty one. Not up to the end: on macOS,
// Node never sees the end of a named pipe, which is what stdin is.
async function readList() {
  let text = '';
  process.stdin.setEncoding('utf8');
  for await (const chunk of process.stdin) {
    text += chunk;
    if (text.startsWith('\n') || text.includes('\n\n')) break;
  }
  return text.split('\n\n')[0].split('\n').filter((line) => line !== '');
}

async function fetchCommand(prefix, source, commit) {
  const require = createRequire(join(prefix, 'noop.js'));
  let entry;
  try {
    entry = require.resolve('skills');
  } catch {
    throw new Error(`the skills package isn't installed in ${prefix}`);
  }
  const { resolveSource, installSkills } = await import(pathToFileURL(entry).href);

  const fetched = await resolveSource(source, { ref: commit });
  try {
    if (fetched.source.commit !== commit) {
      throw new Error(`fetched ${source} at ${fetched.source.commit}, not at ${commit}`);
    }
    // resolveSource doesn't say where it fetched to. It's the one skills-*
    // folder in TMPDIR, as the caller gave this process a fresh TMPDIR.
    const clones = readdirSync(tmpdir()).filter((name) => name.startsWith('skills-'));
    if (clones.length !== 1) throw new Error(`expected one skills-* fetch in ${tmpdir()}, found ${clones.length}`);
    const root = join(tmpdir(), clones[0]);
    print('root', root);
    for (const skill of fetched.skills) {
      if (!skill.path || !existsSync(join(root, skill.path, 'SKILL.md'))) {
        throw new Error(`couldn't find the folder of the skill ${skill.name} in the fetch of ${source}`);
      }
      print('skill', skill.name, skill.path);
    }
    print('listed');

    const names = await readList();
    if (names.length === 0) return;
    const result = await installSkills(fetched, {
      scope: 'global',
      // Only codex: its global folder is the Skill store. Without agents, the
      // package targets whatever agents it detects, such as Claude Code's.
      agents: ['codex'],
      skills: names,
      // SkillSpector doesn't follow symlinks, but installSkills copies what
      // they point at, which would Install bytes that weren't Evaluated.
      // Evaluation Refuses such a skill already; this is the backstop.
      symlinks: 'reject',
    });
    for (const failure of result.failed) {
      throw new Error(`couldn't Install ${failure.skill}: ${failure.message}`);
    }
    for (const name of names) {
      if (!result.installed.some((installed) => installed.skill === name)) throw new Error(`${name} wasn't Installed`);
    }
  } finally {
    await fetched.dispose();
  }
}

function reportCommand(file) {
  let report;
  try {
    report = JSON.parse(readFileSync(file, 'utf8'));
  } catch (error) {
    throw new Error(`couldn't read SkillSpector's report: ${error.message}`);
  }
  const completeness = report?.analysis_completeness;
  const risk = report?.risk_assessment;
  const word = /^[A-Za-z_]+$/;
  if (
    typeof completeness?.is_complete !== 'boolean' ||
    !word.test(completeness.status) ||
    !Number.isFinite(risk?.score) ||
    !word.test(risk.recommendation) ||
    !word.test(risk.max_issue_severity) ||
    !Array.isArray(report.issues)
  ) {
    throw new Error("SkillSpector's report lacks its analysis status, risk assessment or findings");
  }
  print('verdict', completeness.is_complete, completeness.status, risk.score, risk.recommendation, risk.max_issue_severity);

  const rank = { CRITICAL: 4, HIGH: 3, MEDIUM: 2, LOW: 1 };
  const findings = report.issues
    .map((issue, order) => ({ issue, order }))
    .sort((a, b) => (rank[b.issue.severity] ?? 0) - (rank[a.issue.severity] ?? 0) || a.order - b.order);
  for (const { issue } of findings) {
    const where = issue.location?.file ? `${issue.location.file}:${issue.location.start_line ?? '?'}` : '(no file)';
    const matched = String(issue.finding ?? '').replace(/\s+/g, ' ').trim() || '(no text)';
    print('finding', issue.id ?? '?', issue.severity ?? '?', where, matched);
  }
}

const [command, ...args] = process.argv.slice(2);
try {
  if (command === 'fetch' && args.length === 3) {
    await fetchCommand(...args);
  } else if (command === 'report' && args.length === 1) {
    reportCommand(...args);
  } else {
    throw new Error('usage: evaluation.mjs fetch PREFIX SOURCE COMMIT | report FILE');
  }
} catch (error) {
  // The skills package's errors carry a stable code.
  process.stderr.write(`${error.code ? `[${error.code}] ` : ''}${error.message}\n`);
  // Not process.exit(), which could cut short what's still being written.
  process.exitCode = 1;
}
