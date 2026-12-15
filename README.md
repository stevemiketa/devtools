# devtools

My developer Tools for preparing machines and repositories for agent-assisted work. No Tool assumes anything is installed beyond what ships with the operating system: each one checks its Requirements and installs whatever is missing.

There are two Tools:

- `devtools-bootstrap` prepares a Target repo: it Installs skills into a shared Skill store, Links them into the repo, and runs the skills' setup there.
- `devtools-skill` is the one way skills enter the Skill store: it Evaluates each skill with [SkillSpector](https://github.com/NVIDIA/SkillSpector) and Installs or Updates only those that pass. The Bootstrap Installs skills through it.

These terms are defined in [GLOSSARY.md](GLOSSARY.md).

Supported platforms are macOS and Linux distros with `apt-get` (Debian, Ubuntu) or `dnf` (Fedora, RHEL). On anything else, `devtools-bootstrap`, `devtools-skill` and `./check` stop with an "unsupported" message before they check any Requirement.

## Install

Clone devtools, then run `./install` from the clone:

```sh
git clone https://github.com/stevemiketa/devtools.git
cd devtools
./install          # or: make install
```

`./install` needs only bash and what ships with the OS, so it works on a machine without make. It changes three things.

- **`~/bin`**, created if missing, gets a link to each Tool in the clone's `bin/`, such as `~/bin/devtools-bootstrap` → `<clone>/bin/devtools-bootstrap`. Because they're links, `git pull` updates the Tools at once. A `~/bin` entry that already has a Tool's name and isn't devtools' link is left alone, with a warning.
- **`~/.dotfiles/devtools`** is a copy of the clone's `config/devtools`, devtools' shell startup Configuration. Install creates `~/.dotfiles/` if missing, overwrites the copy on every run, and says `created` or `updated` when its contents change. It never touches anything else in `~/.dotfiles/`. Edit `config/devtools` in the clone rather than the copy, and run `./install` again after a `git pull` that changes it.
- **Your login shell's startup file** gets this line at the end, once:

  ```sh
  source "$HOME/.dotfiles/devtools" # added by devtools
  ```

  Which file depends on `$SHELL`:

  | Login shell | Startup file |
  |---|---|
  | zsh | `~/.zshrc`, created if missing |
  | bash | `~/.bash_profile` if it exists, otherwise `~/.bashrc` if it exists. With neither, install creates `~/.bash_profile` on macOS and `~/.bashrc` on Linux, where a `~/.bash_profile` would stop login shells from reading `~/.profile`. |
  | anything else | none: install warns, and you load `~/.dotfiles/devtools` from your own startup file |

`~/.dotfiles/devtools` works in bash and zsh, and is safe to load twice. It:

- puts `~/bin` first on `PATH`;
- runs `brew shellenv` with the `brew` on `PATH`, or else with the one in `/opt/homebrew/bin`, `/usr/local/bin` or `/home/linuxbrew/.linuxbrew/bin`, so a new shell finds a Homebrew that `devtools-bootstrap` just installed;
- adds `~/.local/bin`, where Claude Code, uv and SkillSpector install, once that folder exists;
- keeps one copy of each `PATH` entry it or `brew shellenv` adds. Entries you repeated in your own `PATH` stay as they are.

Open a new shell to pick these up. Running `./install` again is safe, and prints nothing when there's nothing to change.

### Uninstall

```sh
./install --uninstall    # or: make uninstall
```

This removes:

- the `~/bin` links that point into this clone;
- the marked `source` line from `~/.zshrc`, `~/.bash_profile` and `~/.bashrc`, whatever your login shell is now;
- `~/.dotfiles/devtools`.

Everything else stays: the rest of `~/bin`, `~/.dotfiles/` and each startup file, the Requirements, the `skills` package in `~/.local/share/devtools`, the Skill store, and bootstrapped repos.

The `~/bin` links point at the clone where it is now. Before moving or deleting the clone, run `./install --uninstall`, then run `./install` again from the new location.

## Bootstrap a repo

```sh
devtools-bootstrap [TARGET] [--yes]
```

`TARGET` names the Target repo, and defaults to the current directory. It can be any folder inside a git repository: `devtools-bootstrap` works on the repository's top folder, the nearest one at or above `TARGET` that holds `.git` (a file in a git worktree). It refuses a folder outside any git repository before it checks or installs anything.

`--yes` skips the one confirmation before installing or upgrading Requirements. Nothing else changes: `sudo` may still ask for your password when Homebrew is installed, and setup still opens an interactive Claude Code session.

You can also run it straight from the clone as `bin/devtools-bootstrap`, without installing devtools.

After checking `TARGET`, the Bootstrap runs these steps in order.

### 1. Ensure the Requirements

| Requirement | Version | Installed with | Why |
|---|---|---|---|
| Homebrew | any | its official installer | installs the other Requirements |
| git | any | `brew install git` | the Target repo; Homebrew; `devtools-skill` pins sources to a commit |
| Node, with `npm` | 22.20 or later | `brew install node` | runs the `skills` package, which `npm` installs; 22.20 is its minimum |
| uv | any | its official installer, `https://astral.sh/uv/install.sh`, with `UV_INSTALL_DIR=~/.local/bin` and `UV_NO_MODIFY_PATH=1` | installs SkillSpector |
| SkillSpector | 2.13.8 or later | `uv tool install --python 3.13 skillspector==2.13.8` | `devtools-skill` Evaluates skills with it |
| gh | any | `brew install gh` | Matt Pocock's skills use it for GitHub issues |
| Claude Code | any | its official installer, `https://claude.ai/install.sh` | runs the setup skill |

A Requirement is present when its commands are on `PATH` at the required version or later, wherever they came from, such as a Node from nvm. A command that's found but can't report its version counts as missing, like macOS's `git` before the Command Line Tools are installed.

`devtools-bootstrap` checks every Requirement first. If any are missing, it lists them and asks `continue? [y/N]` once; declining stops it without installing anything. The table holds everything `devtools-skill` needs too, so this one confirmation covers step 2. It then installs them in the table's order, checking each one again just before. One that's present by then is skipped, such as git, which Homebrew's prerequisites bring on Linux and the Command Line Tools bring on macOS. After installing Homebrew, uv, SkillSpector or Claude Code, it adds them to its own `PATH`, so the later steps find them in the same run. gh is installed, but never logged in.

- **Homebrew:** `devtools-bootstrap` runs `sudo -v` first. On Linux it then installs Homebrew's prerequisites with `sudo apt-get` (`apt-get update`, then `build-essential procps curl file git`) or `sudo dnf` (the `development-tools` group, then `procps-ng curl file git`). Last, it runs Homebrew's official installer unattended, which on macOS also installs the Xcode Command Line Tools.
- **uv:** its official installer puts `uv` in `~/.local/bin`, on macOS and Linux alike. `UV_INSTALL_DIR` keeps it there even when `XDG_BIN_HOME` or `XDG_DATA_HOME` is set, which the installer would otherwise prefer. `UV_NO_MODIFY_PATH=1` stops it from editing your shell startup files: `~/.dotfiles/devtools` already puts `~/.local/bin` on `PATH`, so devtools stays the only thing managing it.
- **SkillSpector:** uv installs it as a tool, with a prebuilt Python 3.13, and puts `skillspector` in `~/.local/bin`, which `UV_TOOL_BIN_DIR` sets whatever the `XDG_*` variables say. devtools installs exactly 2.13.8, set in one place, `SKILLSPECTOR_VERSION` in `lib/requirements.sh`, so its findings stay stable and Accepted findings keep matching (see [Accept findings](#accept-findings)). As for any Requirement, a newer `skillspector` already on `PATH` is used as it is. That fails closed: Accepted findings are tied to the SkillSpector version that recorded them, so under any other version they count again, and a skill that passes with 2.13.8 may be Refused there, never the reverse. It comes from uv rather than Homebrew because Homebrew has no prebuilt `skillspector` for Intel Macs, or for an Intel Homebrew under Rosetta: there it compiles Rust, LLVM, GCC and Python from source, for hours. uv uses a prebuilt Python and prebuilt packages for the native libraries SkillSpector uses, on every supported platform.
- **Claude Code:** its official installer puts `claude` in `~/.local/bin`, on macOS and Linux alike.

On a Linux distro with neither `apt-get` nor `dnf`, or on any other operating system, `devtools-bootstrap` stops before it checks any Requirement, whether or not Homebrew is installed.

When Homebrew is missing and can't be installed on this Mac, `devtools-bootstrap` stops before asking anything:

- on an Intel Mac, because Homebrew's installer supports only Apple Silicon (an Intel Mac that already has Homebrew works as usual);
- in a shell running under Rosetta on Apple Silicon; run it again from a native arm64 terminal.

A Requirement found below its required version is upgraded with `brew upgrade` when Homebrew installed it, meaning it resolves into Homebrew's Cellar. It's listed alongside the missing ones, under the same confirmation. Otherwise `devtools-bootstrap` stops, naming the command, where it was found and both versions, and leaves the upgrade to you:

```
devtools-bootstrap: node at /Users/me/.nvm/versions/node/v22.19.0/bin/node is version 22.19.0, but 22.20 or later is required. Homebrew didn't install it, so upgrade it yourself, then run devtools-bootstrap again.
```

A too-old SkillSpector always stops `devtools-bootstrap`, even one that Homebrew installed, and the message names the command that upgrades it, `uv tool install --python 3.13 skillspector==2.13.8`. It's never upgraded with `brew upgrade`, which would install whatever version Homebrew ships rather than the one devtools pins.

### 2. Install skills into the Skill store

For each Skill source (today, only `mattpocock/skills`), `devtools-bootstrap` runs its own clone's `devtools-skill`, never one on `PATH`, passing `--yes` through:

```sh
<clone>/bin/devtools-skill install mattpocock/skills
```

`devtools-skill` Evaluates and Installs only the skills the Skill store doesn't hold yet (see [Install and Update skills](#install-and-update-skills)). So a skill published upstream since the last run arrives on the next one. `devtools-bootstrap` never Updates or changes a skill already in the store. A skill in the store that wasn't Installed from that source is left alone, with a warning.

A Refused skill doesn't stop the Bootstrap. `devtools-skill` says why and exits 3; `devtools-bootstrap` warns and carries on with the next steps, so it Links the skills that were Installed, runs setup, and exits 0:

```
devtools-bootstrap: warning: carrying on without the skills from mattpocock/skills that were Refused
```

Any other failure of `devtools-skill`, such as a Skill source that can't be reached or a scan that errors, stops the Bootstrap before Linking, after `devtools-skill`'s own message:

```
devtools-bootstrap: installing skills from mattpocock/skills failed
```

### 3. Link the skills into the Target repo

Each skill in the store from a Skill source gets an absolute link, `TARGET/.claude/skills/<name>` → `~/.agents/skills/<name>`. It also gets a `/.claude/skills/<name>` line in the repo's `.git/info/exclude`, so git ignores it on this machine only. `.gitignore` is never touched.

`.claude/skills` stays a real folder, so the repo's own skills live alongside the links. A name already taken there by anything other than a link into the store is left alone, with a warning, and that skill isn't Linked. Skills in the store that aren't from a Skill source, such as `find-skills`, aren't Linked.

### 4. Remove links to skills gone from the store

Each `TARGET/.claude/skills/<name>` that's a link into the store, however it's written, such as a relative link, but whose skill is no longer there is removed and reported:

```
devtools-bootstrap: removed the link TARGET/.claude/skills/<name>, as <name> is no longer in the Skill store
```

Its line in `.git/info/exclude` stays: it's harmless, and Linking uses it again if the skill comes back. Everything else in `.claude/skills` is left alone: the repo's own skills, links elsewhere, even ones that lead nowhere, and links to skills still in the store.

### 5. Remove duplicate global links

Links in Claude Code's global skills folder, `~/.claude/skills`, that point into the store for a skill the Target repo now Links are removed and reported, so Claude Code doesn't show that skill twice. Anything else there is left alone, including the global link for a skill whose name the Target repo has taken for something else, so that it isn't Linked there.

### 6. Run setup

If neither `AGENTS.md` nor `CLAUDE.md` in the Target repo has a `## Agent skills` line, `devtools-bootstrap` runs `claude "/setup-matt-pocock-skills"` there in an interactive Claude Code session. Answer its questions; the Bootstrap finishes when you exit the session.

Otherwise it skips setup and says how to run it yourself:

```
devtools-bootstrap: skipping setup: TARGET/AGENTS.md already has a "## Agent skills" section
devtools-bootstrap: to run setup yourself: cd TARGET && claude "/setup-matt-pocock-skills"
```

### When a run fails

`devtools-bootstrap` stops at the first failure with a non-zero exit and a message on stderr. Nothing is rolled back, and every step checks before it acts, so fix the cause and run `devtools-bootstrap` again: it carries on where it stopped.

If `devtools-bootstrap` installed Homebrew, uv, SkillSpector or Claude Code, open a new shell afterwards. Once devtools is installed, `~/.dotfiles/devtools` puts them on `PATH` there.

## Install and Update skills

```sh
devtools-skill install SOURCE [--skill NAME]... [--yes]
devtools-skill update [SOURCE] [--skill NAME]... [--yes]
devtools-skill accept SOURCE --skill NAME --reason TEXT
```

`devtools-skill` is the one way skills enter the Skill store. The Bootstrap runs it for each Skill source; run it yourself to Install skills from a source that isn't a Skill source, such as `find-skills` from `vercel-labs/skills`, to Update skills, or to accept findings you've reviewed. You can also run it straight from the clone as `bin/devtools-skill`.

`SOURCE` is a GitHub `owner/repo`, the only kind of source that can be pinned to a commit. Spell it as GitHub does, such as `NVIDIA/SkillSpector`: the Skill store's records, Accepted findings and the `skill-inspector` exemption all match it exactly. A local path, a URL or an `owner/repo@ref` stops `devtools-skill` before it checks any Requirement:

```
devtools-skill: ./skills isn't a GitHub owner/repo, such as mattpocock/skills: only those can be pinned to a commit, so local paths, URLs and @refs aren't supported
```

`devtools-skill` ensures its Requirements, Homebrew, git, Node, uv and SkillSpector, the way the Bootstrap does (see [the table](#1-ensure-the-requirements)), with one confirmation that `--yes` skips. `accept` has no `--yes`. The first time it fetches a source, it installs the `skills` package, `skills@1.10.1`, with npm into `~/.local/share/devtools`, and installs it again whenever the one there isn't that version.

| Exit status | Meaning |
|---|---|
| 0 | everything asked for passed or was already present |
| 1 | a failure: `devtools-skill` stops with a message on stderr, and Installs nothing more |
| 3 | the run finished, but at least one skill was Refused |

`accept` exits 0 or 1.

### Evaluation

For each source, `devtools-skill`:

1. pins the source to the commit at the tip of its default branch, found with `git ls-remote`;
2. fetches it once, at that commit, through the `skills` package's JS API, into a temporary folder;
3. Evaluates each skill it's about to Install or Update, in that fetch, with `skillspector scan <folder> --no-llm --format json --output <report>`, plus `--baseline <file>` when the skill has Accepted findings;
4. Installs the skills that passed from that same fetch into the Skill store, for the `codex` agent only, pinned to that commit;
5. deletes the fetch and SkillSpector's reports, whether the run succeeds, fails or is interrupted.

So what's Installed is exactly what was Evaluated, even if upstream moves on meanwhile, and a Refused skill never reaches the Skill store or any folder an agent reads. Evaluation is static analysis only (`--no-llm`), so it's free and repeatable, and never starts a Claude session. [ADR-0002](docs/adr/0002-evaluate-the-pinned-fetch-that-gets-installed.md) records why it works this way.

A skill passes only when all four of these hold, so that one serious finding is never averaged away by the risk score:

- SkillSpector's analysis is complete, with or without caveats;
- SkillSpector recommends the skill as `SAFE`;
- no `HIGH` or `CRITICAL` finding remains;
- the skill holds no symlink. SkillSpector doesn't follow symlinks, but Installing would copy what they point at, which then wouldn't have been scanned.

Accepted findings don't count toward any of them. A skill holding a symlink is still scanned, so that its Refusal says what SkillSpector found too.

A Refused skill isn't Installed; the skills that passed still are. For each Refused skill, `devtools-skill` prints its risk score, SkillSpector's recommendation, the highest severity and the analysis status, then up to five findings, most severe first (rule, severity, `file:line` and the matched text), and the command that reproduces the scan. It exits 3 once the run finishes:

```
devtools-skill: warning: Refused diagnosing-bugs: risk score 27, CAUTION, highest severity MEDIUM, analysis complete
  PI3 MEDIUM templates/report.md:8 "show instruction"
  PI3 MEDIUM SKILL.md:30 "show instruction"
  to reproduce: git clone https://github.com/mattpocock/skills.git skills && git -C skills checkout <commit> && skillspector scan skills/skills/diagnosing-bugs --no-llm
```

A skill with more than five findings gets an `and N more` line after them. A skill holding symlinks gets `, and it holds symlinks, which SkillSpector doesn't follow` at the end of its first line, and a `symlink: <path>` line for each, before the command. The command to reproduce the scan clones the source into a folder named after the repo, checks out the commit that was Evaluated, and scans the skill's folder with `--no-llm`, as Evaluation did, adding `--baseline <file>` when the skill has Accepted findings. No report files are kept.

One skill skips Evaluation: **SkillSpector's own skill**, `skill-inspector` from `NVIDIA/SkillSpector`, is Installed without it. Source and name must both match exactly, so a `skill-inspector` from any other source, or from `nvidia/skillspector`, is Evaluated. `NVIDIA/SkillSpector` isn't a Skill source, so this skill is Installed only when you ask for it: `devtools-skill install NVIDIA/SkillSpector --skill skill-inspector`.

A scan that errors isn't a Refusal. When SkillSpector exits 2, such as when it hits a limit, `devtools-skill` prints SkillSpector's error and stops with exit 1, as it does when it can't read SkillSpector's report. Nothing from that source is Installed then, not even the skills that passed: an Evaluation that didn't happen never counts as a pass.

### Install skills

`install` Evaluates and Installs the skills that `SOURCE` publishes and the Skill store lacks, or with `--skill NAME`, repeatable, only the skills it names:

```sh
devtools-skill install vercel-labs/skills --skill find-skills
```

- Skills already Installed from `SOURCE` are skipped, not Evaluated, and left unchanged: `install` never changes a skill in the store. When `--skill` names only those, nothing is fetched.
- A skill of the same name in the store from another source is left alone, with a warning.
- `--skill` naming a skill that `SOURCE` doesn't publish stops `install` before anything is Evaluated.

### Update skills

```sh
devtools-skill update                     # every skill in the Skill store
devtools-skill update mattpocock/skills   # only the skills from mattpocock/skills
devtools-skill update --skill tdd         # only tdd
```

Skills are Installed pinned to a commit, and `npx skills update -g` leaves pinned skills alone, so Updating is `devtools-skill update`. It Evaluates each stored skill's version at its source's current commit, and Updates each one that passes: it replaces the stored copy with the one from the fetch it Evaluated, and moves its lock entry to that commit. An Update changes the skill in every Target repo that Links it, which is why the Bootstrap never Updates ([ADR-0001](docs/adr/0001-shared-skill-store-linked-per-repo.md)).

With `SOURCE`, `update` covers the stored skills from `SOURCE`; without it, every stored skill, grouped by the source its lock entry records, with one fetch per source. `--skill NAME`, repeatable, narrows either to the skills it names.

- A skill already at its source's current commit is reported up to date and left alone, not Evaluated. With every one up to date, nothing is fetched.
- A Refused newer version leaves the stored skill exactly as it was, files and lock entry, and `update` exits 3.
- A stored skill that its source no longer publishes is left alone, with a warning.
- `update` never Installs: `--skill` naming a skill that isn't in the store stops it, naming the `devtools-skill install` command to run instead. With nothing to Update, it says so.
- Without `SOURCE`, stored skills whose source isn't a GitHub `owner/repo`, such as a git URL, are left alone, with a warning.

### Accept findings

SkillSpector's static analysis matches text, so a skill can be Refused for text that only describes what it's meant to do, such as a git guardrail skill that names `git reset --hard`. Once you've reviewed such findings and judged them harmless, accept them:

```sh
devtools-skill accept mattpocock/skills --skill diagnosing-bugs --reason "Its bug report template shows what to fill in"
```

`accept` fetches `SOURCE` at its current commit, as Evaluation does, and runs `skillspector baseline <folder> --no-llm --reason TEXT -o <file>` on the skill's folder there, which writes every finding SkillSpector makes in it as Accepted. The file is the skill's own, `config/skillspector-baselines/<owner>/<repo>/<skill>.yaml` in the devtools clone, and it replaces any earlier one. `accept` prints the findings it Accepted and the file it wrote:

```
devtools-skill: Accepting the findings in diagnosing-bugs from mattpocock/skills at <commit>
devtools-skill: Accepted 2 findings in diagnosing-bugs:
  PI3 templates/report.md
  PI3 SKILL.md
devtools-skill: wrote <clone>/config/skillspector-baselines/mattpocock/skills/diagnosing-bugs.yaml: review it, then commit it to devtools
```

Review the file, then commit it, so the skill passes on every machine. `accept` Installs nothing: run `devtools-skill install`, or the Bootstrap, again, and Evaluation then scans the skill with `--baseline <file>`, so its Accepted findings no longer count.

An acceptance covers one exact version of the skill. SkillSpector fingerprints each finding by SkillSpector's version, the file the finding is in and that file's full text, so:

- a finding counts again once the file it's in changes;
- every Accepted finding counts again under any other SkillSpector version, such as after devtools' SkillSpector version changes, or with a newer `skillspector` on `PATH`, until you review it and run `accept` again with that version.

So an acceptance never covers content you haven't seen. A skill whose name holds a `/`, or is `.` or `..`, can't have Accepted findings, and `accept` stops for it.

### Moving an existing Skill store to Evaluation

Skills put in the Skill store before `devtools-skill`, or around it with `npx skills add -g`, were never Evaluated, and nothing checks the store after the fact. To bring an existing store under Evaluation:

1. Move the Skill store and the `skills` CLI's global lock aside, so that no agent reads the skills and devtools no longer counts them as Installed:

   ```sh
   mv ~/.agents/skills ~/.agents/skills.before-evaluation
   mv ~/.agents/.skill-lock.json ~/.agents/.skill-lock.json.before-evaluation
   ```

   With `XDG_STATE_HOME` set, the lock is `$XDG_STATE_HOME/skills/.skill-lock.json` instead. The lock also records skills installed globally for other agents: they stay where they are, but the `skills` CLI no longer tracks them. Delete the two moved copies once you no longer need them.

   Don't use `npx skills remove -g --all` for this. Without `--agent`, `skills@1.10.1` also deletes every skill of the same name from each other agent's global folder, such as one of your own in `~/.claude/skills`. With `--agent codex`, it reports success but leaves the store's copy and its lock entry whenever another agent it finds installed still has that skill, as every agent that reads `~/.agents/skills`, such as Amp, does.
2. Accept the findings you've reviewed, in the skills that Evaluation would Refuse, with `devtools-skill accept`, and commit the files.
3. Run `devtools-bootstrap` again in your Target repos. It Evaluates and Installs the Skill sources' skills, and removes the links to any that were Refused.
4. Install `find-skills` again, as it isn't from a Skill source: `devtools-skill install vercel-labs/skills --skill find-skills`.

## The Skill store

Skills are Installed once into a shared Skill store, `~/.agents/skills`, and Linked into each Target repo, so one copy serves every repo. Upstream recommends the opposite, a copy in each repo; [ADR-0001](docs/adr/0001-shared-skill-store-linked-per-repo.md) records why devtools differs, and [ADR-0002](docs/adr/0002-evaluate-the-pinned-fetch-that-gets-installed.md) why each skill is Evaluated from the one pinned fetch it's Installed from. In short:

- The store is filled for the `codex` agent only, which writes to `~/.agents/skills` and nowhere else. Installing for Claude Code would install into `~/.claude/skills`, making every skill active in every Claude Code session.
- Agents whose global skills folder is `~/.agents/skills` (Codex, Cline, Pi, Warp, Zed and others) see every skill in every repo.
- Updating the store changes every Target repo that Links the skill at once, so `devtools-bootstrap` only adds missing skills. Updating is a deliberate, separate act, `devtools-skill update`, and there's no per-repo pin of skill versions.
- Skills enter the store through `devtools-skill`, Evaluated and pinned to a commit. A skill put there around devtools, such as with `npx skills add -g`, isn't Evaluated.
- The links point into your home folder, so git ignores them through `.git/info/exclude`, and each machine runs `devtools-bootstrap` itself.

Which source a skill came from, and the commit it was Installed at, are read from the `skills` CLI's global lock: `~/.agents/.skill-lock.json`, or `$XDG_STATE_HOME/skills/.skill-lock.json` when `XDG_STATE_HOME` is set.

## Developing devtools

```sh
./check          # or: make check
./check --yes    # install missing Requirements without asking
```

`./check` ensures its own Requirements, shellcheck 0.11 or later, bats-core 1.5 or later and Node 20 or later, with `npm`, with the same single confirmation as `devtools-bootstrap`, and doesn't ask when `CI` is set. They're installed through Homebrew, so when one is missing, Homebrew is ensured too, first. With all three present, `./check` doesn't need Homebrew at all. Then it lints the scripts and tests with shellcheck and runs the tests with `bats test`.

The tests run the real entry points (`./install`, `./check`, `bin/devtools-bootstrap` and `bin/devtools-skill`) the way a user would, and never touch your machine. `HOME` and `TMPDIR` are temporary folders, Target repos are temporary git repos, and external commands such as `brew`, `git`, `node`, `npm`, `uv`, `skillspector`, `claude`, `curl`, `sudo` and `uname` are fakes on a temporary `PATH`. `test/helpers.bash` is the harness. The zsh startup test is skipped when zsh isn't installed.

The fakes behind `devtools-skill` work together:

- Sources are folders in a fake GitHub, which the fake `git ls-remote` and a fake `skills` package, `test/fakes/skills`, read. The fake `npm` installs that package.
- The fake `node` runs `lib/evaluation.mjs` and that package with your real Node, which is why `./check` needs Node.
- The fake `skillspector` writes the JSON report that a test scripts for a skill, or a baseline of its findings, and exits as the real one does.
- uv's official installer is served to the fake `curl`, as Homebrew's and Claude Code's are, and the fake `uv` installs SkillSpector from a fake PyPI.
- `devtools-skill` and the Bootstrap run from a copy of the clone, so the Accepted findings they read and write are the test's own.

The one other test seam is `DEVTOOLS_HOMEBREW_PREFIXES`. Homebrew's installer puts `brew` in fixed folders that can't be faked through `PATH`. Wherever devtools looks for a `brew` that isn't on `PATH`, it looks in `/opt/homebrew`, `/usr/local` and `/home/linuxbrew/.linuxbrew`. That happens in `config/devtools` and after `devtools-bootstrap` installs Homebrew. When this colon-separated variable is set, devtools looks in its folders instead. The tests point it at a sandbox folder, and nothing else should set it.

CI ([`.github/workflows/check.yml`](.github/workflows/check.yml)) runs `make check` on macOS and Ubuntu on every push and pull request.

| Path | What |
|---|---|
| `bin/` | the Tools; `./install` Installs each into `~/bin` |
| `bin/devtools-bootstrap` | the Bootstrap, and the Skill sources |
| `bin/devtools-skill` | `install`, `update` and `accept`: the one way skills enter the Skill store |
| `lib/requirements.sh` | one definition per Requirement, the pinned SkillSpector version, and `ensure_requirements` |
| `lib/evaluation.sh` | Evaluation: the pinned `skills` package, the one pinned fetch, SkillSpector's scan and the pass rule, Accepted findings, and Installing from the fetch |
| `lib/evaluation.mjs` | the Node helper that drives the `skills` package's JS API and reads SkillSpector's JSON reports for `lib/evaluation.sh` |
| `lib/skills.sh` | the Skill store: reading the `skills` CLI's global lock, Linking, and removing links |
| `lib/messages.sh` | the `info`, `warn` and `die` messages every Tool prints, and its `continue? [y/N]` question (`ask`) |
| `lib/files.sh` | checking for a whole line in a text file, and adding one at the end |
| `lib/platform.sh` | telling the supported platforms apart: macOS, Linux with `apt-get`, Linux with `dnf` |
| `config/devtools` | the shell startup Configuration that install copies to `~/.dotfiles/devtools` |
| `config/skillspector-baselines/` | the Accepted findings: one SkillSpector baseline per skill, at `<owner>/<repo>/<skill>.yaml`, written by `devtools-skill accept`, which creates the folder |
| `install`, `check` | install and uninstall; lint and test |
| `test/` | the bats tests, and the fake `skills` package in `test/fakes/skills` |

- **Add a Requirement:** define `requirement_<name>` in `lib/requirements.sh`, then list it, as `name` or `'name>=VERSION'`, in the Tool's `REQUIREMENTS`. A Requirement installed with a Homebrew formula brings Homebrew in when it's missing, whether or not the Tool lists Homebrew. Likewise, one whose installer runs another Requirement, named in its `req_needs`, brings that one in, as SkillSpector brings uv.
- **Add a Skill source:** add its GitHub `owner/repo`, spelled as GitHub spells it, to `SKILL_SOURCES` in `bin/devtools-bootstrap`.
- **Change SkillSpector's version:** change `SKILLSPECTOR_VERSION` in `lib/requirements.sh`. An older SkillSpector then stops the Tools with the `uv tool install` command that upgrades it, and every Accepted finding counts again until it's Accepted again.
- **Add a Tool:** put an executable in `bin/`, and run `./install` again to Install it.
