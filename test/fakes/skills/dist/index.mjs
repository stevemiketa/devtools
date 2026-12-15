// A fake of the skills package's JS API at 1.10.1, for the tests: the fake
// npm (see npm_script in test/helpers.bash) installs it in place of the real
// one, and the real lib/evaluation.mjs imports it under the real Node.
//
// It fakes only what devtools uses, the way skills@1.10.1 does it (read from
// its dist/ and run against GitHub), and throws on anything else:
//
// - resolveSource('OWNER/REPO', { ref }) fetches the repo from the fake
//   GitHub (see `publishes`) into a fresh skills-XXXXXX folder in tmpdir(),
//   and fails as the real one does when the repo is missing, the commit isn't
//   its default branch's, or GitHub can't be reached (see `offline`). It
//   finds each skill as skills/FOLDER/SKILL.md, named by its frontmatter, and
//   records the repo as GitHub spells it, whatever the case of OWNER/REPO.
// - installSkills(skillSource, { scope: 'global', agents: ['codex'], ... })
//   copies the chosen skills from that fetch into ~/.agents/skills, and
//   records each one in the global lock, as the real one does for a pinned
//   fetch. With symlinks: 'reject', a skill holding a symlink stops it before
//   it writes anything.
//
// Every call is recorded in the tests' call log (see `calls`), as
// `skills.resolveSource SOURCE OPTIONS` and `skills.installSkills FETCH
// OPTIONS`, where FETCH is the folder that resolveSource fetched into and
// OPTIONS is JSON.

import { createHash } from 'node:crypto';
import {
  appendFileSync,
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';

// The test's sandbox, written next to this file by the fake npm.
const { sandbox, calls } = JSON.parse(readFileSync(new URL('./sandbox.json', import.meta.url), 'utf8'));
const github = join(sandbox, 'github');

// Like the real package, which reads HOME once, when it's imported.
const home = homedir();

export const version = '1.10.1';

// The real package's errors are diagnostics: an Error with a stable code.
class Diagnostic extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

function record(...words) {
  appendFileSync(calls, `${words.join(' ')}\n`);
}

function folders(dir) {
  if (!existsSync(dir)) return [];
  return readdirSync(dir, { withFileTypes: true })
    .filter((entry) => entry.isDirectory())
    .map((entry) => entry.name);
}

// The fake GitHub's repo for OWNER/REPO, matched without regard to case, as
// GitHub matches it.
function findRepo(owner, repo) {
  for (const o of folders(github)) {
    if (o.toLowerCase() !== owner.toLowerCase()) continue;
    for (const r of folders(join(github, o))) {
      if (r.toLowerCase() === repo.toLowerCase()) return { dir: join(github, o, r), fullName: `${o}/${r}` };
    }
  }
  return undefined;
}

function discoverSkills(clone) {
  const skills = [];
  for (const folder of folders(join(clone, 'skills')).sort()) {
    const manifest = join(clone, 'skills', folder, 'SKILL.md');
    if (!existsSync(manifest)) continue;
    const text = readFileSync(manifest, 'utf8');
    const name = /^name: (.+)$/m.exec(text)?.[1];
    const description = /^description: (.+)$/m.exec(text)?.[1];
    if (name && description) skills.push(Object.freeze({ name, description, path: `skills/${folder}` }));
  }
  return skills;
}

const fetches = new WeakMap();

export async function resolveSource(source, options = {}) {
  record('skills.resolveSource', source, JSON.stringify(options));
  const match = /^([^/\s]+)\/([^/\s]+)$/.exec(source);
  if (!match) throw new Error(`fake skills: only GitHub owner/repo sources are faked, not ${source}`);
  const found = findRepo(match[1], match[2]);
  const url = `https://github.com/${found ? found.fullName : source}.git`;
  if (existsSync(join(sandbox, 'offline'))) {
    throw new Diagnostic(
      'SKILLS_GIT_CLONE_FAILED',
      `Failed to clone ${url}: fatal: unable to access '${url}/': Could not resolve host: github.com`,
    );
  }
  if (!found) throw new Diagnostic('SKILLS_GIT_AUTH_FAILED', `Authentication failed for ${url}.`);
  const head = readFileSync(join(found.dir, '.git', 'HEAD'), 'utf8').trim();
  const commit = options.ref ?? head;
  if (commit !== head) {
    throw new Diagnostic('SKILLS_GIT_CLONE_FAILED', `Failed to clone ${url}: fatal: remote error: upload-pack: not our ref ${commit}`);
  }

  const clone = mkdtempSync(join(tmpdir(), 'skills-'));
  cpSync(found.dir, clone, { recursive: true, verbatimSymlinks: true });
  const skills = Object.freeze(discoverSkills(clone));
  const dispose = async () => {
    rmSync(clone, { recursive: true, force: true });
    fetches.get(handle).disposed = true;
  };
  const handle = Object.freeze({
    source: Object.freeze({ input: source, type: 'github', url, ...(options.ref && { ref: options.ref }), commit }),
    skills,
    dispose,
  });
  fetches.set(handle, { clone, fullName: found.fullName, disposed: false });
  if (skills.length === 0) {
    await dispose();
    throw new Diagnostic('SKILLS_NO_VALID_SKILLS', 'No valid skills found. Skills require a SKILL.md with name and description.');
  }
  return handle;
}

function symlinksIn(dir, rel = '') {
  const links = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const entryRel = rel ? `${rel}/${entry.name}` : entry.name;
    if (entry.isSymbolicLink()) links.push(entryRel);
    else if (entry.isDirectory() && entry.name !== '.git') links.push(...symlinksIn(join(dir, entry.name), entryRel));
  }
  return links;
}

function sortKeys(value) {
  if (Array.isArray(value)) return value.map(sortKeys);
  if (value === null || typeof value !== 'object') return value;
  return Object.fromEntries(
    Object.keys(value)
      .sort()
      .map((key) => [key, sortKeys(value[key])]),
  );
}

export async function installSkills(source, options = {}) {
  const fetched = typeof source === 'string' ? undefined : fetches.get(source);
  record('skills.installSkills', fetched ? fetched.clone : String(source), JSON.stringify(options));
  if (typeof source !== 'string' && options.ref !== undefined) {
    throw new Diagnostic('SKILLS_INVALID_OPTION_VALUE', 'ref must be used with a source string; pass it to resolveSource() instead');
  }
  if (typeof source === 'string') {
    throw new Error('fake skills: Installing from a source string fetches it again, which devtools never does, so it is not faked');
  }
  if (!fetched) {
    throw new Diagnostic('SKILLS_INVALID_OPTION_VALUE', 'source must be a source string or a SkillSource returned by resolveSource()');
  }
  if (fetched.disposed) throw new Diagnostic('SKILLS_SOURCE_DISPOSED', 'The skill source was disposed.');
  if (options.scope !== 'global' || JSON.stringify(options.agents) !== '["codex"]' || options.mode !== undefined) {
    throw new Error("fake skills: only scope: 'global', agents: ['codex'] and the default mode are faked");
  }

  const requested = options.skills ?? [];
  let chosen = source.skills;
  if (requested.length > 0 && !requested.includes('*')) {
    const missing = requested.filter((name) => !source.skills.some((skill) => skill.name === name));
    if (missing.length > 0) throw new Diagnostic('SKILLS_NO_MATCHING_SKILLS', `No matching skills found for: ${missing.join(', ')}`);
    chosen = source.skills.filter((skill) => requested.includes(skill.name));
  }
  if (options.symlinks === 'reject') {
    const links = chosen.flatMap((skill) => symlinksIn(join(fetched.clone, skill.path)).map((link) => `${skill.name}: ${link}`));
    if (links.length > 0) {
      throw new Diagnostic('SKILLS_SKILL_CONTAINS_SYMLINKS', ['Skills contain symlinks:', ...links.map((link) => `  - ${link}`)].join('\n'));
    }
  }

  const store = join(home, '.agents', 'skills');
  const lockPath = process.env.XDG_STATE_HOME
    ? join(process.env.XDG_STATE_HOME, 'skills', '.skill-lock.json')
    : join(home, '.agents', '.skill-lock.json');
  const lock = existsSync(lockPath) ? JSON.parse(readFileSync(lockPath, 'utf8')) : { dismissed: {}, skills: {}, version: 3 };
  const now = new Date().toISOString();
  const installed = [];
  for (const skill of chosen) {
    const path = join(store, skill.name);
    rmSync(path, { recursive: true, force: true });
    mkdirSync(store, { recursive: true });
    cpSync(join(fetched.clone, skill.path), path, {
      recursive: true,
      dereference: true,
      filter: (from) => !['.git', 'metadata.json'].includes(basename(from)) || from === join(fetched.clone, skill.path),
    });
    lock.skills[skill.name] = {
      commit: source.source.commit,
      installedAt: lock.skills[skill.name]?.installedAt ?? now,
      ...(source.source.ref && { ref: source.source.ref }),
      skillFolderHash: createHash('sha1').update(`${fetched.fullName} ${skill.path} ${source.source.commit}`).digest('hex'),
      skillPath: `${skill.path}/SKILL.md`,
      source: fetched.fullName,
      sourceType: 'github',
      sourceUrl: source.source.url,
      updatedAt: now,
    };
    installed.push({ skill: skill.name, agent: 'codex', scope: 'global', mode: 'copy', path });
  }
  mkdirSync(dirname(lockPath), { recursive: true });
  writeFileSync(lockPath, `${JSON.stringify(sortKeys(lock), null, 2)}\n`);
  return { source: source.source, installed, skipped: [], failed: [] };
}
