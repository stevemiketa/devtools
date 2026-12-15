#!/usr/bin/env bats
# The test harness itself: the helpers every other test file relies on.

load helpers.bash
setup() { setup_sandbox; }

@test "a fake records each call's arguments, in order" {
  fake brew

  brew install gh
  brew upgrade node

  [ "$(calls brew)" = "$(printf 'brew install gh\nbrew upgrade node')" ]
}

@test "calls of several fakes, or of every fake, are listed in the order they were made" {
  fake sudo
  fake curl
  fake uname

  sudo -v
  uname -s
  curl -fsSL https://example.com/install.sh
  sudo apt-get update

  [ "$(calls sudo curl)" = "$(printf '%s\n' \
    "sudo -v" \
    "curl -fsSL https://example.com/install.sh" \
    "sudo apt-get update")" ]
  [ "$(calls)" = "$(printf '%s\n' \
    "sudo -v" \
    "uname -s" \
    "curl -fsSL https://example.com/install.sh" \
    "sudo apt-get update")" ]
}

@test "forget_calls forgets every call recorded so far" {
  fake brew
  brew install gh

  forget_calls
  brew install node

  [ "$(calls)" = "brew install node" ]
}

@test "a fake returns scripted output, chosen by its arguments, in place of the real command" {
  fake uname 'case $1 in -s) echo Linux ;; -m) echo aarch64 ;; esac'

  run -0 uname -s
  [ "$output" = "Linux" ]

  run -0 uname -m
  [ "$output" = "aarch64" ]
}

@test "a fake returns a scripted exit status" {
  fake brew 'echo "Error: No formulae found" >&2; exit 1'

  run -1 brew install nonexistent

  [ "$output" = "Error: No formulae found" ]
}

@test "the sandbox hides the real HOME and anything installed outside the system folders" {
  [ "$HOME" = "$BATS_TEST_TMPDIR/home" ]
  [ -z "$(ls -A "$HOME")" ]
  [ -z "$(command -v brew)" ]
}

@test "git_repo creates a real git repository, even while git is faked" {
  fake git

  git_repo target

  [ -d target/.git ]
  [ "$(calls git)" = "" ]
}

@test "hide makes the system's own copy of a command unfindable, and leaves the rest of the system and fakes alone" {
  hide git brew
  fake brew

  [ -z "$(command -v git)" ]
  [ "$(command -v brew)" = "$FAKES/brew" ]
  [ -n "$(command -v ls)" ]
}

@test "a fake Homebrew reports its version, prefix and Cellar" {
  fake_homebrew

  [ "$(brew --version)" = "Homebrew 7.0.21" ]
  [ "$(brew --prefix)" = "$BREW_PREFIX" ]
  [ "$(brew --cellar)" = "$BREW_PREFIX/Cellar" ]
}

@test "a fake Homebrew installs a bottle into its Cellar and links it into its bin, like the real one" {
  fake_homebrew
  bottle gh 2.95.0 gh 'echo "gh version 2.95.0 (2026-06-17)"'

  run -0 brew install gh

  [ "$(readlink "$BREW_PREFIX/bin/gh")" = "../Cellar/gh/2.95.0/bin/gh" ]
  [ "$(gh --version)" = "gh version 2.95.0 (2026-06-17)" ]
}

@test "a fake Homebrew upgrades an installed formula to its bottle" {
  fake_homebrew
  formula node@22 22.10.0 node 'echo v22.10.0'
  bottle node@22 22.21.0 node 'echo v22.21.0'
  [ "$(node --version)" = "v22.10.0" ]

  run -0 brew upgrade node@22

  [ "$(node --version)" = "v22.21.0" ]
  [ ! -e "$BREW_PREFIX/Cellar/node@22/22.10.0" ]
}

@test "a fake curl downloads what is served at a URL, and fails like the real one on any other URL" {
  serve https://example.com/install.sh 'echo installed'

  run -0 curl -fsSL https://example.com/install.sh
  [ "$output" = "echo installed" ]

  run -22 curl -fsSL https://example.com/missing.sh
  [ "$output" = "curl: (22) The requested URL returned error: 404" ]
}

@test "Homebrew's fake official installer installs the fake Homebrew at its prefix without putting it on PATH, and records how it ran" {
  homebrew_installer

  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

  [ -z "$(command -v brew)" ]
  [ "$("$BREW_PREFIX/bin/brew" --version)" = "Homebrew 7.0.21" ]
  [ "$(calls homebrew-installer)" = "homebrew-installer NONINTERACTIVE=1" ]
}

@test "a fake Homebrew's shellenv puts it first on PATH, like the real one's" {
  homebrew_installer
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

  eval "$("$BREW_PREFIX/bin/brew" shellenv bash)"

  [ "$(command -v brew)" = "$BREW_PREFIX/bin/brew" ]
  [ "$HOMEBREW_PREFIX" = "$BREW_PREFIX" ]
  [ "$PATH" = "$BREW_PREFIX/bin:$BREW_PREFIX/sbin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "a fake Homebrew fails to install a formula that has no bottle" {
  fake_homebrew

  run -1 brew install gh

  [ "$output" = 'Error: No available formula with the name "gh".' ]
  [ ! -e "$BREW_PREFIX/bin/gh" ]
}

@test "in_store puts skills in the Skill store and records them in the global lock as skills@1.10.1's add does, unpinned, at the source's commit" {
  publishes mattpocock/skills grill-me
  in_store mattpocock/skills tdd
  commit=$(commit_of mattpocock/skills)

  [ "$(ls "$HOME/.agents/skills")" = tdd ]
  cmp "$HOME/.agents/skills/tdd/SKILL.md" github/mattpocock/skills/skills/tdd/SKILL.md
  # As skills@1.10.1 writes an entry for a skill outside any plugin, with no
  # ref, as `add` records none.
  [ "$(cat "$HOME/.agents/.skill-lock.json")" = "{
  \"dismissed\": {},
  \"skills\": {
    \"tdd\": {
      \"commit\": \"$commit\",
      \"installedAt\": \"2026-12-13T22:19:22.993Z\",
      \"skillFolderHash\": \"00b896d811adffad747c7ca30078d909d60c7f93\",
      \"skillPath\": \"skills/tdd/SKILL.md\",
      \"source\": \"mattpocock/skills\",
      \"sourceType\": \"github\",
      \"sourceUrl\": \"https://github.com/mattpocock/skills.git\",
      \"updatedAt\": \"2026-12-13T22:19:22.993Z\"
    }
  },
  \"version\": 3
}" ]

  in_store someone/skills diagnose
  [ "$(ls "$HOME/.agents/skills")" = "$(printf '%s\n' diagnose tdd)" ]
  [ "$(stored diagnose source)" = someone/skills ]
  [ "$(stored tdd source)" = mattpocock/skills ]
}

@test "in_store keeps the global lock under XDG_STATE_HOME when that's set, like skills@1.10.1" {
  export XDG_STATE_HOME=$HOME/state

  in_store mattpocock/skills tdd

  [ -f "$HOME/state/skills/.skill-lock.json" ]
  [ "$(stored tdd source)" = mattpocock/skills ]
  [ -d "$HOME/.agents/skills/tdd" ]
  [ ! -e "$HOME/.agents/.skill-lock.json" ]
}

@test "uv's fake official installer and the fake uv tool install put commands where the real ones do: UV_INSTALL_DIR or UV_TOOL_BIN_DIR, else XDG_BIN_HOME, else XDG_DATA_HOME/../bin, else ~/.local/bin" {
  skillspector_on_pypi 2.13.8
  # install_uv [NAME=VALUE...]: run uv's fake official installer with
  # NAME=VALUE... in its environment, as `curl | env ... sh` would.
  install_uv() {
    uv_installer
    env UV_NO_MODIFY_PATH=1 "$@" /bin/bash -c "$(curl -fsSL https://astral.sh/uv/install.sh)"
  }

  install_uv XDG_BIN_HOME="$HOME/xdg/bin" XDG_DATA_HOME="$HOME/data/share"
  [ -x "$HOME/xdg/bin/uv" ]
  install_uv XDG_DATA_HOME="$HOME/data/share"
  [ -x "$HOME/data/bin/uv" ]
  install_uv UV_INSTALL_DIR="$HOME/chosen" XDG_BIN_HOME="$HOME/xdg/bin"
  [ -x "$HOME/chosen/uv" ]
  install_uv
  [ -x "$HOME/.local/bin/uv" ]

  uv=$HOME/.local/bin/uv
  rm -r "$HOME/xdg" "$HOME/data"
  env XDG_BIN_HOME="$HOME/xdg/bin" XDG_DATA_HOME="$HOME/data/share" "$uv" tool install skillspector==2.13.8
  [ -x "$HOME/xdg/bin/skillspector" ]
  env XDG_DATA_HOME="$HOME/data/share" "$uv" tool install skillspector==2.13.8
  [ -x "$HOME/data/bin/skillspector" ]
  env UV_TOOL_BIN_DIR="$HOME/chosen" XDG_BIN_HOME="$HOME/xdg/bin" "$uv" tool install skillspector==2.13.8
  [ -x "$HOME/chosen/skillspector" ]
  [ ! -e "$HOME/.local/bin/skillspector" ]
  "$uv" tool install skillspector==2.13.8
  [ -x "$HOME/.local/bin/skillspector" ]
}

@test "a fake git answers ls-remote from the fake GitHub, whatever the case of owner/repo, and fails like the real one for a repo it lacks" {
  fake git "$(git_script)"
  publishes mattpocock/skills tdd
  first=$(commit_of mattpocock/skills)

  run -0 git ls-remote https://github.com/mattpocock/skills.git HEAD
  [ "$output" = "$(printf '%s\tHEAD' "$first")" ]
  [[ $first =~ ^[0-9a-f]{40}$ ]]

  publishes mattpocock/skills grill-me
  run -0 git ls-remote https://github.com/MattPocock/Skills.git HEAD
  [ "$output" = "$(printf '%s\tHEAD' "$(commit_of mattpocock/skills)")" ]
  [ "$(commit_of mattpocock/skills)" != "$first" ]

  GIT_TERMINAL_PROMPT=0 run -128 git ls-remote https://github.com/mattpocock/skillz.git HEAD
  [ "$output" = "fatal: could not read Username for 'https://github.com': terminal prompts disabled" ]
}

@test "a fake npm installs the fake skills package, which fetches the fake GitHub at a pinned commit into TMPDIR, and Installs from that fetch as skills@1.10.1 does" {
  fake npm "$(npm_script)"
  publishes mattpocock/skills grill-me tdd
  commit=$(commit_of mattpocock/skills)
  npm install --prefix "$HOME/.local/share/devtools" --save-exact skills@1.10.1 >/dev/null

  run -0 "$REAL_NODE" --input-type=module -e "
    const skills = '$HOME/.local/share/devtools/node_modules/skills/dist/index.mjs';
    const { resolveSource, installSkills } = await import(skills);
    const fetched = await resolveSource('mattpocock/skills', { ref: '$commit' });
    console.log(fetched.source.commit);
    for (const skill of fetched.skills) console.log(skill.name, skill.path);
    await installSkills(fetched, { scope: 'global', agents: ['codex'], skills: ['tdd'], symlinks: 'reject' });
    await fetched.dispose();"

  [ "$output" = "$(printf '%s\n' "$commit" "grill-me skills/grill-me" "tdd skills/tdd")" ]
  [ "$(ls "$HOME/.agents/skills")" = tdd ]
  # As skills@1.10.1 writes a pinned fetch's entry, timestamps aside.
  [ "$(sed -E 's/"20[0-9-]+T[0-9:.]+Z"/"TIME"/' "$HOME/.agents/.skill-lock.json")" = "{
  \"dismissed\": {},
  \"skills\": {
    \"tdd\": {
      \"commit\": \"$commit\",
      \"installedAt\": \"TIME\",
      \"ref\": \"$commit\",
      \"skillFolderHash\": \"$(stored tdd skillFolderHash)\",
      \"skillPath\": \"skills/tdd/SKILL.md\",
      \"source\": \"mattpocock/skills\",
      \"sourceType\": \"github\",
      \"sourceUrl\": \"https://github.com/mattpocock/skills.git\",
      \"updatedAt\": \"TIME\"
    }
  },
  \"version\": 3
}" ]
  [ -z "$(ls -A "$TMPDIR")" ]
  [ "$(calls skills.resolveSource)" = "skills.resolveSource mattpocock/skills {\"ref\":\"$commit\"}" ]
}

@test "a fake SkillSpector writes the report scripted for a skill, or a clean one, and exits like the real one: 1 above a score of 50, 2 when it can't scan" {
  fake skillspector "$(skillspector_script 2.13.8)"
  mkdir -p skills/tdd skills/wizard skills/zoom-out skills/grill-me
  # read_report FILE: print the report's verdict fields, one line.
  read_report() {
    "$REAL_NODE" -e '
      const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
      const a = r.analysis_completeness, k = r.risk_assessment;
      console.log(a.is_complete, a.status, k.score, k.severity, k.recommendation, k.max_issue_severity,
        r.issues.map((i) => `${i.id}@${i.location.file}:${i.location.start_line}=${i.finding}`).join(","));' "$1"
  }

  run -0 skillspector --version
  [ "$output" = "SkillSpector v2.13.8" ]

  run -0 skillspector scan skills/grill-me --no-llm --format json --output clean.json
  [ "$output" = "Report saved to: clean.json" ]
  [ "$(read_report clean.json)" = "true complete 0 LOW SAFE NONE " ]

  skillspector_reports tdd 62 complete 'SC2 HIGH scripts/run.sh:3 git reset --hard' 'DE1 LOW SKILL.md:9 settings'
  run -1 skillspector scan skills/tdd --no-llm --format json --output tdd.json
  [ "$(read_report tdd.json)" = "true complete 62 HIGH DO_NOT_INSTALL HIGH SC2@scripts/run.sh:3=git reset --hard,DE1@SKILL.md:9=settings" ]

  # SkillSpector never recommends an incomplete scan as SAFE.
  skillspector_reports wizard 5 partial 'DE1 LOW SKILL.md:2 .env'
  run -0 skillspector scan skills/wizard --no-llm --format json --output wizard.json
  [ "$(read_report wizard.json)" = "false partial 5 LOW CAUTION LOW DE1@SKILL.md:2=.env" ]

  skillspector_fails zoom-out "Skill has 5001 files, more than the limit of 5000"
  run -2 skillspector scan skills/zoom-out --no-llm --format json --output zoom-out.json
  [ "$output" = "Error: Skill has 5001 files, more than the limit of 5000" ]
  [ ! -e zoom-out.json ]
}

@test "a fake SkillSpector writes a baseline of every finding a scan reports, in SkillSpector's YAML, and scans with a --baseline like the real one" {
  fake skillspector "$(skillspector_script 2.13.8)"
  mkdir -p skills/tdd skills/wizard skills/zoom-out baselines
  # findings_in FILE: print the score, recommendation and rule ids of a report.
  findings_in() {
    "$REAL_NODE" -e '
      const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
      console.log(r.risk_assessment.score, r.risk_assessment.recommendation, r.issues.map((i) => i.id).join(","));' "$1"
  }

  skillspector_reports tdd 62 complete 'SC2 HIGH scripts/run.sh:3 git reset --hard' 'DE1 LOW SKILL.md:9 settings'
  run -0 skillspector baseline skills/tdd --no-llm --reason "Blocks git reset --hard, as it should" -o baselines/tdd.yaml
  [ "$output" = "Wrote baseline with 2 suppressed finding(s) to: baselines/tdd.yaml" ]
  [[ "$(cat baselines/tdd.yaml)" =~ ^"# SkillSpector baseline — findings listed here are suppressed on future scans.
# Edit 'reason' fields and add glob 'rules' as needed. See docs/SUPPRESSION.md.
version: 2
scanner_version: 2.13.8
rules: []
fingerprints:
- hash: sha256:"[0-9a-f]{64}"
  rule_id: SC2
  file: scripts/run.sh
  reason: Blocks git reset --hard, as it should
- hash: sha256:"[0-9a-f]{64}"
  rule_id: DE1
  file: SKILL.md
  reason: Blocks git reset --hard, as it should"$ ]]

  # With a baseline, a scan reports what's scripted for that.
  skillspector_reports_with_baseline tdd 0 complete
  run -0 skillspector scan skills/tdd --no-llm --baseline baselines/tdd.yaml --format json --output tdd.json
  [ "$(findings_in tdd.json)" = "0 SAFE " ]

  # An incomplete scan still makes a baseline, with a warning. Without a
  # report scripted for a scan with a baseline, the baseline's findings
  # still count.
  skillspector_reports wizard 5 partial 'DE1 LOW SKILL.md:2 .env'
  run -0 skillspector baseline skills/wizard --no-llm -o baselines/wizard.yaml
  has_line "Warning: Scan analysis is incomplete; the baseline accepts only observed findings and coverage gaps remain."
  has_line "Wrote baseline with 1 suppressed finding(s) to: baselines/wizard.yaml"
  grep -qx '  reason: Accepted finding (auto-generated baseline)' baselines/wizard.yaml
  run -0 skillspector scan skills/wizard --no-llm --baseline baselines/wizard.yaml --format json --output wizard.json
  [ "$(findings_in wizard.json)" = "5 CAUTION DE1" ]

  run -0 skillspector baseline skills/zoom-out --no-llm --reason Harmless -o baselines/zoom-out.yaml
  [ "$output" = "Wrote baseline with 0 suppressed finding(s) to: baselines/zoom-out.yaml" ]
  [ "$(tail -1 baselines/zoom-out.yaml)" = "fingerprints: []" ]

  run -2 skillspector scan skills/tdd --no-llm --baseline baselines/none.yaml --format json --output tdd.json
  [ "$output" = "Error: Baseline file not found: baselines/none.yaml" ]

  skillspector_reports zoom-out 0 failed
  rm baselines/zoom-out.yaml
  run -2 skillspector baseline skills/zoom-out --no-llm -o baselines/zoom-out.yaml
  [ "$output" = "Error: Cannot generate baseline because scan execution failed. Run 'skillspector scan' to inspect analysis completeness, resolve the failures, and retry." ]
  [ ! -e baselines/zoom-out.yaml ]

  run -2 skillspector baseline skills/tdd --no-llm --reason " " -o baselines/tdd.yaml
  [ "$output" = "Error: baseline fingerprint reason must be non-empty" ]
}
