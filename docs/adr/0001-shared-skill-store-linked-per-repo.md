# Skills live in one shared store and are linked into each repo

Matt Pocock's skills are installed once into a shared Skill store at `~/.agents/skills` and symlinked into each Target repo's `.claude/skills/`, so one copy serves every repo. Upstream recommends the opposite: a per-project install that copies the skills into the repo and pins them in `skills-lock.json`. The store is filled with `npx skills add -g -a codex`, because `-a claude-code` skips `~/.agents/skills` and installs straight into `~/.claude/skills`, which would make every skill active in every Claude Code session and duplicate the repo links.

## Considered Options

- **Per-project install pinned by `skills-lock.json`** (upstream's recommendation, and how this repo was first set up): every repo carries its own copies.
- **Claude Code plugin**: updates itself, but works only in Claude Code and is the same in every repo.
- **A store no agent reads** (a git clone under `~/.local/share`): avoids the side effect on other agents below, but gives up the `skills` CLI and `npx skills update -g`.

## Consequences

- Agents whose global skill folder is `~/.agents/skills` (Codex, Cline, Pi, Warp, Zed and others) see every skill in every repo.
- Updating the store changes every linked repo at once, so the Bootstrap never changes a skill already in it; it only adds missing ones. Updating is a deliberate, separate act: `devtools-skill update`, which Evaluates the new version first ([ADR-0002](0002-evaluate-the-pinned-fetch-that-gets-installed.md)).
- There is no per-repo pin of skill versions.
- The links point into the user's home directory, so they are excluded from git through `.git/info/exclude`, and each machine runs the Bootstrap itself.
