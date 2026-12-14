# devtools

My developer Tools for preparing machines and repositories for agent-assisted work. No Tool assumes anything is installed beyond what ships with the operating system: each one checks its Requirements and installs whatever is missing.

There is one Tool so far, `devtools-bootstrap`. It prepares a Target repo: it Installs skills into a shared Skill store, Links them into the repo, and runs the skills' setup there. These terms are defined in [GLOSSARY.md](GLOSSARY.md).

Supported platforms are macOS and Linux distros with `apt-get` (Debian, Ubuntu) or `dnf` (Fedora, RHEL). On anything else, `devtools-bootstrap` and `./check` stop with an "unsupported" message before they check any Requirement.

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
- adds `~/.local/bin`, where Claude Code installs, once that folder exists;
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

Everything else stays: the rest of `~/bin`, `~/.dotfiles/` and each startup file, the Requirements, the Skill store, and bootstrapped repos.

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
| git | any | `brew install git` | the Target repo; Homebrew |
| Node, with `npx` | 22.20 or later | `brew install node` | the `skills` CLI's minimum |
| gh | any | `brew install gh` | Matt Pocock's skills use it for GitHub issues |
| Claude Code | any | its official installer, `https://claude.ai/install.sh` | runs the setup skill |

A Requirement is present when its commands are on `PATH` at the required version or later, wherever they came from, such as a Node from nvm. A command that's found but can't report its version counts as missing, like macOS's `git` before the Command Line Tools are installed.

`devtools-bootstrap` checks every Requirement first. If any are missing, it lists them and asks `continue? [y/N]` once; declining stops it without installing anything. It then installs them in the table's order, checking each one again just before. One that's present by then is skipped, such as git, which Homebrew's prerequisites bring on Linux and the Command Line Tools bring on macOS. After installing Homebrew or Claude Code, it adds them to its own `PATH`, so the later steps find them in the same run. gh is installed, but never logged in.

- **Homebrew:** `devtools-bootstrap` runs `sudo -v` first. On Linux it then installs Homebrew's prerequisites with `sudo apt-get` (`apt-get update`, then `build-essential procps curl file git`) or `sudo dnf` (the `development-tools` group, then `procps-ng curl file git`). Last, it runs Homebrew's official installer unattended, which on macOS also installs the Xcode Command Line Tools.
- **Claude Code:** its official installer puts `claude` in `~/.local/bin`, on macOS and Linux alike.

On a Linux distro with neither `apt-get` nor `dnf`, or on any other operating system, `devtools-bootstrap` stops before it checks any Requirement, whether or not Homebrew is installed.

When Homebrew is missing and can't be installed on this Mac, `devtools-bootstrap` stops before asking anything:

- on an Intel Mac, because Homebrew's installer supports only Apple Silicon (an Intel Mac that already has Homebrew works as usual);
- in a shell running under Rosetta on Apple Silicon; run it again from a native arm64 terminal.

A Requirement found below its required version is upgraded with `brew upgrade` when Homebrew installed it, meaning it resolves into Homebrew's Cellar. It's listed alongside the missing ones, under the same confirmation. Otherwise `devtools-bootstrap` stops, naming the command, where it was found and both versions, and leaves the upgrade to you:

```
devtools-bootstrap: node at /Users/me/.nvm/versions/node/v22.19.0/bin/node is version 22.19.0, but 22.20 or later is required. Homebrew didn't install it, so upgrade it yourself, then run bootstrap again.
```

### 2. Install skills into the Skill store

For each Skill source (today, only `mattpocock/skills`), `devtools-bootstrap` asks the pinned `skills` CLI for the source's current skills:

```sh
NO_COLOR=1 npx --yes skills@1.10.1 add mattpocock/skills --list
```

Then it Installs only those the Skill store doesn't hold yet:

```sh
npx --yes skills@1.10.1 add mattpocock/skills -g -a codex --skill <missing…> -y
```

So a skill published upstream since the last run arrives on the next one. `devtools-bootstrap` never updates or changes a skill already in the store. A skill in the store that the `skills` CLI didn't Install from that source is left alone, with a warning.

### 3. Link the skills into the Target repo

Each skill in the store from a Skill source gets an absolute link, `TARGET/.claude/skills/<name>` → `~/.agents/skills/<name>`. It also gets a `/.claude/skills/<name>` line in the repo's `.git/info/exclude`, so git ignores it on this machine only. `.gitignore` is never touched.

`.claude/skills` stays a real folder, so the repo's own skills live alongside the links. A name already taken there by anything other than a link into the store is left alone, with a warning, and that skill isn't Linked. Skills in the store that aren't from a Skill source, such as `find-skills`, aren't Linked.

### 4. Remove duplicate global links

Links in Claude Code's global skills folder, `~/.claude/skills`, that point into the store for a skill the Target repo now Links are removed and reported, so Claude Code doesn't show that skill twice. Anything else there is left alone, including the global link for a skill whose name the Target repo has taken for something else, so that it isn't Linked there.

### 5. Run setup

If neither `AGENTS.md` nor `CLAUDE.md` in the Target repo has a `## Agent skills` line, `devtools-bootstrap` runs `claude "/setup-matt-pocock-skills"` there in an interactive Claude Code session. Answer its questions; the Bootstrap finishes when you exit the session.

Otherwise it skips setup and says how to run it yourself:

```
devtools-bootstrap: skipping setup: TARGET/AGENTS.md already has a "## Agent skills" section
devtools-bootstrap: to run setup yourself: cd TARGET && claude "/setup-matt-pocock-skills"
```

### When a run fails

`devtools-bootstrap` stops at the first failure with a non-zero exit and a message on stderr. Nothing is rolled back, and every step checks before it acts, so fix the cause and run `devtools-bootstrap` again: it carries on where it stopped.

If `devtools-bootstrap` installed Homebrew or Claude Code, open a new shell afterwards. Once devtools is installed, `~/.dotfiles/devtools` puts them on `PATH` there.

## The Skill store

Skills are Installed once into a shared Skill store, `~/.agents/skills`, and Linked into each Target repo, so one copy serves every repo. Upstream recommends the opposite, a copy in each repo; [ADR-0001](docs/adr/0001-shared-skill-store-linked-per-repo.md) records why devtools differs. In short:

- The store is filled with `-a codex`, which writes to `~/.agents/skills` and nowhere else. `-a claude-code` would install into `~/.claude/skills`, making every skill active in every Claude Code session.
- Agents whose global skills folder is `~/.agents/skills` (Codex, Cline, Pi, Warp, Zed and others) see every skill in every repo.
- Updating the store would change every linked repo at once, so `devtools-bootstrap` only adds missing skills. Updating is a deliberate, separate act, and there's no per-repo pin of skill versions.
- The links point into your home folder, so git ignores them through `.git/info/exclude`, and each machine runs `devtools-bootstrap` itself.

Which source a skill came from is read from the `skills` CLI's global lock: `~/.agents/.skill-lock.json`, or `$XDG_STATE_HOME/skills/.skill-lock.json` when `XDG_STATE_HOME` is set.

## Developing devtools

```sh
./check          # or: make check
./check --yes    # install missing Requirements without asking
```

`./check` ensures its own Requirements, shellcheck 0.11 or later and bats-core 1.5 or later, with the same single confirmation as `devtools-bootstrap`, and doesn't ask when `CI` is set. They're installed through Homebrew, so when one is missing, Homebrew is ensured too, first. With both present, `./check` doesn't need Homebrew at all. Then it lints the scripts and tests with shellcheck and runs the tests with `bats test`.

The tests run the real entry points (`./install`, `./check` and `bin/devtools-bootstrap`) the way a user would, and never touch your machine. `HOME` is a temporary folder, Target repos are temporary git repos, and external commands such as `brew`, `npx`, `claude`, `curl`, `sudo` and `uname` are fakes on a temporary `PATH`. `test/helpers.bash` is the harness. The zsh startup test is skipped when zsh isn't installed.

The one other test seam is `DEVTOOLS_HOMEBREW_PREFIXES`. Homebrew's installer puts `brew` in fixed folders that can't be faked through `PATH`. Wherever devtools looks for a `brew` that isn't on `PATH`, it looks in `/opt/homebrew`, `/usr/local` and `/home/linuxbrew/.linuxbrew`. That happens in `config/devtools` and after `devtools-bootstrap` installs Homebrew. When this colon-separated variable is set, devtools looks in its folders instead. The tests point it at a sandbox folder, and nothing else should set it.

CI ([`.github/workflows/check.yml`](.github/workflows/check.yml)) runs `make check` on macOS and Ubuntu on every push and pull request.

| Path | What |
|---|---|
| `bin/` | the Tools; `./install` Installs each into `~/bin` |
| `lib/requirements.sh` | one definition per Requirement, and `ensure_requirements` |
| `lib/skills.sh` | Installing into the Skill store, Linking, and the pinned `skills` CLI version |
| `lib/messages.sh` | the `info`, `warn` and `die` messages every Tool prints, and its `continue? [y/N]` question (`ask`) |
| `lib/files.sh` | checking for a whole line in a text file, and adding one at the end |
| `lib/platform.sh` | telling the supported platforms apart: macOS, Linux with `apt-get`, Linux with `dnf` |
| `config/devtools` | the shell startup Configuration that install copies to `~/.dotfiles/devtools` |
| `install`, `check` | install and uninstall; lint and test |
| `test/` | the bats tests |

- **Add a Requirement:** define `requirement_<name>` in `lib/requirements.sh`, then list it, as `name` or `'name>=VERSION'`, in the Tool's `REQUIREMENTS`. A Requirement installed with a Homebrew formula brings Homebrew in when it's missing, whether or not the Tool lists Homebrew.
- **Add a Skill source:** add its GitHub `owner/repo` to `SKILL_SOURCES` in `bin/devtools-bootstrap`.
- **Add a Tool:** put an executable in `bin/`, and run `./install` again to Install it.
