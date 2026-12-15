#!/usr/bin/env bats
# devtools-skill: read the command and its SOURCE, ensure the Requirements,
# uv and SkillSpector among them, then Evaluate each skill with SkillSpector
# and Install those that pass, from the one pinned fetch they were Evaluated
# in (ADR-0002). Or Accept a skill's findings, so that they no longer count.

load helpers.bash

setup() {
  setup_sandbox
  # Every Requirement starts missing, even where the system has its own copy.
  # Installers and package managers are only what a test fakes, so nothing
  # ever runs against the real machine.
  hide brew git node npx npm curl sudo sysctl uv skillspector
  # The machine is an Apple Silicon Mac.
  fake uname 'case $1 in -s) echo Darwin ;; -m) echo arm64 ;; esac'
  # devtools-skill runs from a copy of the clone under test (see copy_clone).
  copy_clone
  BASELINES=$CLONE/config/skillspector-baselines
}

skill() {
  "$CLONE/bin/devtools-skill" "$@"
}

# no_fetch_left: the Tool left nothing in TMPDIR: no fetch, no report.
no_fetch_left() {
  if [ -n "$(ls -A "$TMPDIR")" ]; then
    printf 'left in TMPDIR:\n%s\n' "$(ls -A "$TMPDIR")" >&2
    return 1
  fi
}

# scanned: print the folder of each skill that SkillSpector scanned, in
# order, one per line.
scanned() {
  calls skillspector | while read -r _ command folder _; do
    [ "$command" != scan ] || printf '%s\n' "$folder"
  done
}

@test "./install Installs devtools-skill into ~/bin as a link into the clone, and ./install --uninstall removes it" {
  run -0 "$REPO/install"

  [ "$(readlink "$HOME/bin/devtools-skill")" = "$REPO/bin/devtools-skill" ]
  has_line "install: installed $HOME/bin/devtools-skill"

  run -0 "$REPO/install" --uninstall

  [ ! -L "$HOME/bin/devtools-skill" ]
  has_line "install: removed $HOME/bin/devtools-skill"
}

@test "devtools-skill run through its ~/bin link finds the shared modules in the clone" {
  "$REPO/install"

  run -1 "$HOME/bin/devtools-skill"

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: usage: devtools-skill install SOURCE [--skill NAME]... [--yes]" \
    "devtools-skill: usage: devtools-skill update [SOURCE] [--skill NAME]... [--yes]" \
    "devtools-skill: usage: devtools-skill accept SOURCE --skill NAME --reason TEXT")" ]
}

@test "no command, an unknown command or option, a missing or second SOURCE, or --skill without NAME stops with the usage line, before checking any Requirement" {
  commands="$(printf '%s\n' \
    "devtools-skill: usage: devtools-skill install SOURCE [--skill NAME]... [--yes]" \
    "devtools-skill: usage: devtools-skill update [SOURCE] [--skill NAME]... [--yes]" \
    "devtools-skill: usage: devtools-skill accept SOURCE --skill NAME --reason TEXT")"
  usage="devtools-skill: usage: devtools-skill install SOURCE [--skill NAME]... [--yes]"

  run -1 skill
  [ "$output" = "$commands" ]

  run -1 skill bogus mattpocock/skills
  [ "$output" = "$commands" ]

  run -1 skill --yes install mattpocock/skills
  [ "$output" = "$commands" ]

  run -1 skill install mattpocock/skills --bogus
  [ "$output" = "$usage" ]

  run -1 skill install
  [ "$output" = "$usage" ]

  run -1 skill install --skill tdd --yes
  [ "$output" = "$usage" ]

  run -1 skill install mattpocock/skills vercel-labs/skills
  [ "$output" = "$usage" ]

  run -1 skill install mattpocock/skills --skill
  [ "$output" = "$usage" ]

  run -1 skill install mattpocock/skills --skill --yes
  [ "$output" = "$usage" ]

  [ -z "$(calls)" ]
}

@test "with every Requirement present, install asks nothing and installs no Requirement before it Evaluates and Installs skills" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills grill-me tdd
  commit=$(commit_of mattpocock/skills)

  run -0 skill install mattpocock/skills --skill tdd --skill grill-me </dev/null

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: tdd, grill-me" \
    "devtools-skill: installing skills from mattpocock/skills: tdd, grill-me")" ]
  [ "$(brew_changes)" = "" ]
  [ "$(calls curl)" = "" ]
  [ "$(calls uv)" = "uv --version" ]
}

@test "Node counts as present with npm, which installs the skills package, even without npx; a Node without npm, such as Debian's nodejs, counts as missing" {
  fake_homebrew
  has_git
  formula node 26.4.0 node "$(node_script)"
  formula node 26.4.0 npm "$(npm_script)"
  has_uv
  has_skillspector
  # So that nothing is left to Install once the Requirements are.
  in_store mattpocock/skills tdd

  run -0 skill install mattpocock/skills --skill tdd </dev/null

  [ "$output" = "" ]

  rm "$BREW_PREFIX/bin/npm"
  run -1 skill install mattpocock/skills --skill tdd <<<n

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: missing Requirements to install: Node 22.20 or later" \
    "devtools-skill: continue? [y/N] n" \
    "devtools-skill: stopped without installing anything")" ]
}

@test "a SOURCE that isn't a GitHub owner/repo, such as a local path, a URL or owner/repo@ref, stops with a clear message, before checking any Requirement" {
  skill_requirements_present
  mkdir -p my/skills

  # shellcheck disable=SC2088 # a ~ that the user's shell didn't expand
  for source in my/skills/ ./my/skills /tmp/skills '~/skills' . \
    https://github.com/mattpocock/skills git@github.com:mattpocock/skills.git \
    mattpocock/skills@v1.0 mattpocock/skills/skills/tdd mattpocock mattpocock/..; do
    run -1 skill install "$source" --yes
    [ "$output" = "devtools-skill: $source isn't a GitHub owner/repo, such as mattpocock/skills: only those can be pinned to a commit, so local paths, URLs and @refs aren't supported" ]
  done

  [ -z "$(calls)" ]
}

@test "missing uv and SkillSpector are listed together and the user is asked once; declining installs nothing" {
  fake_homebrew
  has_git
  has_node
  uv_installer
  skillspector_on_pypi 2.13.8

  run -1 skill install mattpocock/skills <<<n

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: missing Requirements to install: uv, SkillSpector 2.13.8 or later" \
    "devtools-skill: continue? [y/N] n" \
    "devtools-skill: stopped without installing anything")" ]
  [ "$(calls curl uv-installer uv)" = "" ]
}

@test "--yes installs uv with its official installer, which leaves the shell startup files alone, then SkillSpector with that uv in the same run, without asking" {
  fake_homebrew
  has_git
  has_node
  uv_installer
  skillspector_on_pypi 2.13.8
  # So that nothing is left to Install once the Requirements are.
  in_store mattpocock/skills tdd

  run -0 skill install mattpocock/skills --skill tdd --yes </dev/null

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: missing Requirements to install: uv, SkillSpector 2.13.8 or later" \
    "devtools-skill: installing uv" \
    "devtools-skill: installing SkillSpector")" ]
  [ "$(calls curl uv-installer uv)" = "$(printf '%s\n' \
    "curl -fsSL https://astral.sh/uv/install.sh" \
    "uv-installer UV_NO_MODIFY_PATH=1" \
    "uv --version" \
    "uv tool install --python 3.13 skillspector==2.13.8")" ]
  [ ! -e "$HOME/.profile" ]
  [ ! -e "$HOME/.zshrc" ]
  [ "$(brew_changes)" = "" ]
}

@test "uv and SkillSpector are installed into ~/.local/bin and found in the same run, even when XDG_BIN_HOME or XDG_DATA_HOME would put them elsewhere" {
  fake_homebrew
  has_git
  has_node
  uv_installer
  skillspector_on_pypi 2.13.8
  # So that nothing is left to Install once the Requirements are.
  in_store mattpocock/skills tdd
  export XDG_BIN_HOME=$HOME/xdg/bin XDG_DATA_HOME=$HOME/data/share

  run -0 skill install mattpocock/skills --skill tdd --yes </dev/null

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: missing Requirements to install: uv, SkillSpector 2.13.8 or later" \
    "devtools-skill: installing uv" \
    "devtools-skill: installing SkillSpector")" ]
  [ -x "$HOME/.local/bin/uv" ]
  [ -x "$HOME/.local/bin/skillspector" ]
  [ ! -e "$HOME/xdg" ]
  [ ! -e "$HOME/data" ]
}

@test "with uv present, missing SkillSpector is installed with exactly uv tool install --python 3.13 skillspector==2.13.8, and found later in the same run" {
  fake_homebrew
  has_git
  has_node
  has_uv
  skillspector_on_pypi 2.13.8
  skillspector_on_pypi 2.14.0
  publishes mattpocock/skills tdd

  run -0 skill install mattpocock/skills --yes

  [ "$(calls uv skillspector | sed -n 1,3p)" = "$(printf '%s\n' \
    "uv --version" \
    "uv tool install --python 3.13 skillspector==2.13.8" \
    "skillspector --version")" ]
  [ "$("$HOME/.local/bin/skillspector" --version)" = "SkillSpector v2.13.8" ]
  # The SkillSpector just installed Evaluated tdd.
  [ "$(scanned | wc -l)" -eq 1 ]
  [ -d "$HOME/.agents/skills/tdd" ]
}

@test "a failed uv tool install stops the run with uv's error and a clear message" {
  fake_homebrew
  has_git
  has_node
  has_uv # but PyPI has no SkillSpector 2.13.8

  run -1 skill install mattpocock/skills --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: missing Requirements to install: SkillSpector 2.13.8 or later" \
    "devtools-skill: installing SkillSpector" \
    "  × No solution found when resolving dependencies:" \
    "  ╰─▶ Because there is no version of skillspector==2.13.8 and you require skillspector==2.13.8, we can conclude that your requirements are unsatisfiable." \
    "devtools-skill: uv tool install --python 3.13 skillspector==2.13.8 failed")" ]
}

@test "a SkillSpector older than 2.13.8 stops the run before asking anything, naming the uv tool install command that upgrades it" {
  fake_homebrew
  has_git
  has_node
  has_uv
  has_skillspector 2.13.0
  skillspector_on_pypi 2.13.8

  run -1 skill install mattpocock/skills <<<y

  [ "$output" = "devtools-skill: skillspector at $HOME/.local/bin/skillspector is version 2.13.0, but 2.13.8 or later is required. Upgrade it yourself with \`uv tool install --python 3.13 skillspector==2.13.8\`, then run devtools-skill again." ]
  [ "$(calls uv)" = "uv --version" ]
}

@test "a SkillSpector older than 2.13.8 that Homebrew installed stops the run too, naming the uv tool install command, and is never upgraded with brew upgrade" {
  fake_homebrew
  has_git
  has_node
  has_uv
  formula skillspector 2.12.0 skillspector "$(skillspector_script 2.12.0)"
  bottle skillspector 2.14.0 skillspector "$(skillspector_script 2.14.0)"
  skillspector_on_pypi 2.13.8

  run -1 skill install mattpocock/skills --yes </dev/null

  [ "$output" = "devtools-skill: skillspector at $BREW_PREFIX/bin/skillspector is version 2.12.0, but 2.13.8 or later is required. Upgrade it yourself with \`uv tool install --python 3.13 skillspector==2.13.8\`, then run devtools-skill again." ]
  [ "$(brew_changes)" = "" ]
  [ "$(calls uv)" = "uv --version" ]
}

@test "install Evaluates each skill that SOURCE publishes and the Skill store lacks, Installs those that pass into the store, for codex only, and leaves no fetch behind" {
  skill_requirements_present
  publishes mattpocock/skills grill-me tdd
  commit=$(commit_of mattpocock/skills)

  run -0 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: installing skills@1.10.1 into $HOME/.local/share/devtools with npm" \
    "" \
    "added 4 packages in 1s" \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: grill-me, tdd" \
    "devtools-skill: installing skills from mattpocock/skills: grill-me, tdd")" ]
  [ "$(scanned | wc -l)" -eq 2 ]
  for name in grill-me tdd; do
    cmp "$HOME/.agents/skills/$name/SKILL.md" "github/mattpocock/skills/skills/$name/SKILL.md"
    [ "$(stored "$name" source)" = mattpocock/skills ]
  done
  [ ! -e "$HOME/.claude" ]
  no_fetch_left
}

@test "install pins SOURCE to the full SHA of its default branch's commit and fetches it once: what's Installed is what was Evaluated, even when upstream moves on meanwhile" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills tdd
  pinned=$(commit_of mattpocock/skills)
  cp github/mattpocock/skills/skills/tdd/SKILL.md evaluated.md
  # While tdd is being scanned, upstream pushes a change to it.
  upstream=$BATS_TEST_TMPDIR/github/mattpocock/skills
  while_scanning tdd "echo 'Changed upstream.' >> '$upstream/skills/tdd/SKILL.md'
    echo 1111111111111111111111111111111111111111 > '$upstream/.git/HEAD'"

  run -0 skill install mattpocock/skills

  [ "$(calls git skills.resolveSource)" = "$(printf '%s\n' \
    "git --version" \
    "git ls-remote https://github.com/mattpocock/skills.git HEAD" \
    "skills.resolveSource mattpocock/skills {\"ref\":\"$pinned\"}")" ]
  cmp "$HOME/.agents/skills/tdd/SKILL.md" evaluated.md
  [ "$(stored tdd ref)" = "$pinned" ]
  [ "$(stored tdd commit)" = "$pinned" ]
  # SkillSpector scanned the skill's folder in the very fetch it was
  # Installed from.
  read -r _ fetch _ <<<"$(calls skills.installSkills)"
  [ "$(scanned)" = "$fetch/skills/tdd" ]
  no_fetch_left
}

@test "install installs the skills package with npm, at the version SKILLS_PACKAGE_SPEC pins, into ~/.local/share/devtools, and only once" {
  skill_requirements_present
  publishes mattpocock/skills tdd

  run -0 skill install mattpocock/skills

  [ "$(calls npm)" = "npm install --prefix $HOME/.local/share/devtools --save-exact --ignore-scripts --no-audit --no-fund --no-update-notifier skills@1.10.1" ]
  grep -qx '    "skills": "1.10.1"' "$HOME/.local/share/devtools/package.json"

  publishes mattpocock/skills grill-me
  forget_calls
  run -0 skill install mattpocock/skills

  [ "$(calls npm)" = "" ]
  [ -d "$HOME/.agents/skills/grill-me" ]
}

@test "install installs the skills package again when the one there isn't at the pinned version" {
  skill_requirements_present
  publishes mattpocock/skills tdd
  mkdir -p "$HOME/.local/share/devtools/node_modules/skills"
  printf '{\n  "name": "skills",\n  "version": "1.9.0"\n}\n' >"$HOME/.local/share/devtools/node_modules/skills/package.json"

  run -0 skill install mattpocock/skills

  [ "$(calls npm)" = "npm install --prefix $HOME/.local/share/devtools --save-exact --ignore-scripts --no-audit --no-fund --no-update-notifier skills@1.10.1" ]
  [ -d "$HOME/.agents/skills/tdd" ]
}

@test "a failed npm install stops install with npm's error and a clear message, before fetching anything" {
  skill_requirements_present
  publishes mattpocock/skills tdd
  formula node 26.4.0 npm 'printf "%s\n" "npm error code ETIMEDOUT" "npm error network request to https://registry.npmjs.org/skills failed, reason: connect ETIMEDOUT" >&2; exit 1'

  run -1 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: installing skills@1.10.1 into $HOME/.local/share/devtools with npm" \
    "npm error code ETIMEDOUT" \
    "npm error network request to https://registry.npmjs.org/skills failed, reason: connect ETIMEDOUT" \
    "devtools-skill: couldn't install skills@1.10.1 into $HOME/.local/share/devtools with npm")" ]
  [ "$(calls skills.resolveSource)" = "" ]
  no_fetch_left
}

@test "a SOURCE missing from GitHub stops install with git's error and a clear message, without git asking for a username, and before installing the skills package" {
  skill_requirements_present

  run -1 skill install mattpocock/skillz

  [ "$output" = "$(printf '%s\n' \
    "fatal: could not read Username for 'https://github.com': terminal prompts disabled" \
    "devtools-skill: couldn't find mattpocock/skillz's default branch on GitHub")" ]
  [ "$(calls npm skills.resolveSource)" = "" ]
  no_fetch_left
}

@test "a skill SkillSpector recommends only with CAUTION is Refused: it isn't Installed, its summary and the command that reproduces it are printed, the rest are Installed, and install exits 3" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills diagnosing-bugs tdd
  commit=$(commit_of mattpocock/skills)
  skillspector_reports diagnosing-bugs 27 complete \
    'PI3 MEDIUM templates/report.md:8 show instruction' \
    'PI3 MEDIUM SKILL.md:30 show instruction'

  run -3 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: diagnosing-bugs, tdd" \
    "devtools-skill: warning: Refused diagnosing-bugs: risk score 27, CAUTION, highest severity MEDIUM, analysis complete" \
    '  PI3 MEDIUM templates/report.md:8 "show instruction"' \
    '  PI3 MEDIUM SKILL.md:30 "show instruction"' \
    "  to reproduce: git clone https://github.com/mattpocock/skills.git skills && git -C skills checkout $commit && skillspector scan skills/skills/diagnosing-bugs --no-llm" \
    "devtools-skill: installing skills from mattpocock/skills: tdd")" ]
  [ ! -e "$HOME/.agents/skills/diagnosing-bugs" ]
  [ -z "$(stored diagnosing-bugs source)" ]
  [ -d "$HOME/.agents/skills/tdd" ]
  no_fetch_left
}

@test "a skill SkillSpector says DO_NOT_INSTALL is Refused, with its five most severe findings, and install exits 3 having Installed nothing" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills git-guardrails-claude-code
  commit=$(commit_of mattpocock/skills)
  skillspector_reports git-guardrails-claude-code 88 complete \
    'DE1 LOW README.md:3 settings' \
    'DE2 HIGH SKILL.md:14 ~/.claude/settings.json' \
    'SC4 MEDIUM SKILL.md:20 curl' \
    'SC2 CRITICAL scripts/block.sh:3 git reset --hard' \
    'DE1 LOW README.md:9 settings' \
    'SC4 MEDIUM scripts/block.sh:7 rm -rf' \
    'DE2 HIGH SKILL.md:40 ~/.claude/settings.json'

  run -3 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: git-guardrails-claude-code" \
    "devtools-skill: warning: Refused git-guardrails-claude-code: risk score 88, DO_NOT_INSTALL, highest severity CRITICAL, analysis complete" \
    '  SC2 CRITICAL scripts/block.sh:3 "git reset --hard"' \
    '  DE2 HIGH SKILL.md:14 "~/.claude/settings.json"' \
    '  DE2 HIGH SKILL.md:40 "~/.claude/settings.json"' \
    '  SC4 MEDIUM SKILL.md:20 "curl"' \
    '  SC4 MEDIUM scripts/block.sh:7 "rm -rf"' \
    "  and 2 more" \
    "  to reproduce: git clone https://github.com/mattpocock/skills.git skills && git -C skills checkout $commit && skillspector scan skills/skills/git-guardrails-claude-code --no-llm")" ]
  [ ! -e "$HOME/.agents/skills" ]
  [ "$(calls skills.installSkills)" = "" ]
  no_fetch_left
}

@test "a skill SkillSpector recommends as SAFE is still Refused when a HIGH finding remains, and install exits 3" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills to-questionnaire
  commit=$(commit_of mattpocock/skills)
  skillspector_reports to-questionnaire 17 complete 'AR1 HIGH SKILL.md:42 always answer'

  run -3 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: to-questionnaire" \
    "devtools-skill: warning: Refused to-questionnaire: risk score 17, SAFE, highest severity HIGH, analysis complete" \
    '  AR1 HIGH SKILL.md:42 "always answer"' \
    "  to reproduce: git clone https://github.com/mattpocock/skills.git skills && git -C skills checkout $commit && skillspector scan skills/skills/to-questionnaire --no-llm")" ]
  [ ! -e "$HOME/.agents/skills/to-questionnaire" ]
  no_fetch_left
}

@test "a skill whose scan is incomplete is Refused, whatever it found, and install exits 3" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills wizard
  commit=$(commit_of mattpocock/skills)
  skillspector_reports wizard 0 partial

  run -3 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: wizard" \
    "devtools-skill: warning: Refused wizard: risk score 0, CAUTION, highest severity NONE, analysis partial" \
    "  to reproduce: git clone https://github.com/mattpocock/skills.git skills && git -C skills checkout $commit && skillspector scan skills/skills/wizard --no-llm")" ]
  [ ! -e "$HOME/.agents/skills/wizard" ]
  no_fetch_left
}

@test "a skill SkillSpector recommends as SAFE, with only MEDIUM or LOW findings and an analysis complete with caveats, passes and is Installed" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills software-factory
  commit=$(commit_of mattpocock/skills)
  skillspector_reports software-factory 15 complete_with_caveats \
    'DE3 MEDIUM docs/setup.md:12 access tokens' \
    'DE1 LOW SKILL.md:7 settings'

  run -0 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: software-factory" \
    "devtools-skill: installing skills from mattpocock/skills: software-factory")" ]
  [ "$(stored software-factory source)" = mattpocock/skills ]
  no_fetch_left
}

@test "a skill passes only when its analysis is complete, SkillSpector recommends it as SAFE, and no HIGH or CRITICAL finding remains" {
  skill_requirements_present
  skills_package_installed
  # One skill per case, named STATUS-RECOMMENDATION-HIGHEST.
  for status in complete complete_with_caveats partial; do
    for score in 10 30 60; do
      for highest in NONE LOW MEDIUM HIGH CRITICAL; do
        case $score in 10) recommendation=SAFE ;; 30) recommendation=CAUTION ;; 60) recommendation=DO_NOT_INSTALL ;; esac
        name=$(printf '%s-%s-%s' "$status" "$recommendation" "$highest" | tr '[:upper:]_' '[:lower:]-')
        publishes mattpocock/skills "$name"
        if [ "$highest" = NONE ]; then
          skillspector_reports "$name" "$score" "$status"
        else
          skillspector_reports "$name" "$score" "$status" "XX1 $highest SKILL.md:1 something"
        fi
      done
    done
  done

  run -3 skill install mattpocock/skills

  [ "$(ls "$HOME/.agents/skills")" = "$(printf '%s\n' \
    complete-safe-low \
    complete-safe-medium \
    complete-safe-none \
    complete-with-caveats-safe-low \
    complete-with-caveats-safe-medium \
    complete-with-caveats-safe-none)" ]
}

@test "a scan that exits 2 stops install with SkillSpector's error and a clear message, and nothing from that source is Installed, not even what passed" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills grill-me tdd zoom-out
  commit=$(commit_of mattpocock/skills)
  skillspector_fails tdd "Skill has 5001 files, more than the limit of 5000"

  run -1 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: grill-me, tdd, zoom-out" \
    "Error: Skill has 5001 files, more than the limit of 5000" \
    "devtools-skill: SkillSpector couldn't Evaluate tdd, so nothing from mattpocock/skills is Installed")" ]
  [ ! -e "$HOME/.agents/skills" ]
  [ "$(calls skills.installSkills)" = "" ]
  [ "$(scanned | wc -l)" -eq 2 ]
  no_fetch_left
}

@test "a report that can't be read stops install with a clear message, and nothing from that source is Installed" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills grill-me tdd
  commit=$(commit_of mattpocock/skills)
  skillspector_writes tdd '{ "skill": { "name": "tdd" } }'

  run -1 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: grill-me, tdd" \
    "SkillSpector's report lacks its analysis status, risk assessment or findings" \
    "devtools-skill: couldn't read SkillSpector's report on tdd, so nothing from mattpocock/skills is Installed")" ]
  [ ! -e "$HOME/.agents/skills" ]
  no_fetch_left

  skillspector_writes tdd '{ "skill": { "name": "tdd" }, "risk_assessment": {'
  run -1 skill install mattpocock/skills
  [ "${lines[${#lines[@]}-1]}" = "devtools-skill: couldn't read SkillSpector's report on tdd, so nothing from mattpocock/skills is Installed" ]
  [ ! -e "$HOME/.agents/skills" ]
  no_fetch_left
}

@test "a fetch that fails stops install with the skills package's error and a clear message, and leaves nothing behind" {
  skill_requirements_present
  skills_package_installed
  # A repo with no skills in it.
  mkdir -p github/someone/notes
  pushed someone/notes
  commit=$(commit_of someone/notes)

  run -1 skill install someone/notes

  [ "$output" = "$(printf '%s\n' \
    "[SKILLS_NO_VALID_SKILLS] No valid skills found. Skills require a SKILL.md with name and description." \
    "devtools-skill: couldn't fetch someone/notes at $commit")" ]
  no_fetch_left
}

@test "interrupting install while it Evaluates, as with Ctrl-C, Installs nothing and leaves nothing behind" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills grill-me tdd
  while_scanning tdd 'kill -INT $PPID'

  run -130 skill install mattpocock/skills

  [ ! -e "$HOME/.agents/skills" ]
  [ "$(calls skills.installSkills)" = "" ]
  no_fetch_left
}

@test "--skill, repeatable, limits install to the skills it names" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills grill-me tdd zoom-out
  commit=$(commit_of mattpocock/skills)

  run -0 skill install mattpocock/skills --skill zoom-out --skill tdd

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: zoom-out, tdd" \
    "devtools-skill: installing skills from mattpocock/skills: zoom-out, tdd")" ]
  [ "$(ls "$HOME/.agents/skills")" = "$(printf '%s\n' tdd zoom-out)" ]
  [ "$(scanned | wc -l)" -eq 2 ]
}

@test "--skill naming a skill that SOURCE doesn't publish stops install with a clear message, before Evaluating anything" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills grill-me tdd

  run -1 skill install mattpocock/skills --skill tdd --skill grill-you

  [ "$output" = "devtools-skill: mattpocock/skills doesn't publish a skill named grill-you" ]
  [ "$(scanned)" = "" ]
  [ ! -e "$HOME/.agents/skills" ]
  no_fetch_left
}

@test "skills already Installed from SOURCE are skipped, not Evaluated and unchanged; with --skill naming only those, install fetches nothing" {
  skill_requirements_present
  skills_package_installed
  in_store mattpocock/skills grill-me
  publishes mattpocock/skills tdd
  echo 'Changed upstream.' >>github/mattpocock/skills/skills/grill-me/SKILL.md
  pushed mattpocock/skills
  cp "$HOME/.agents/skills/grill-me/SKILL.md" stored.md
  commit=$(commit_of mattpocock/skills)

  run -0 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: tdd" \
    "devtools-skill: installing skills from mattpocock/skills: tdd")" ]
  [ "$(scanned)" = "$(calls skills.installSkills | cut -d' ' -f2)/skills/tdd" ]
  cmp "$HOME/.agents/skills/grill-me/SKILL.md" stored.md

  forget_calls
  run -0 skill install mattpocock/skills --skill grill-me --skill tdd

  [ "$output" = "" ]
  [ "$(calls skills.resolveSource skillspector)" = "skillspector --version" ]
  [[ "$(calls git)" != *ls-remote* ]]
}

@test "a skill in the Skill store from another source is left alone, not Evaluated, with a warning" {
  skill_requirements_present
  skills_package_installed
  in_store someone/skills tdd
  publishes mattpocock/skills grill-me tdd
  commit=$(commit_of mattpocock/skills)

  run -0 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: warning: $HOME/.agents/skills/tdd wasn't installed from mattpocock/skills, so it's left alone" \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: grill-me" \
    "devtools-skill: installing skills from mattpocock/skills: grill-me")" ]
  [ "$(stored tdd source)" = someone/skills ]
  [ "$(stored grill-me source)" = mattpocock/skills ]
}

@test "SkillSpector's own skill, skill-inspector from exactly NVIDIA/SkillSpector, is Installed the same way, but without Evaluation" {
  skill_requirements_present
  skills_package_installed
  publishes NVIDIA/SkillSpector skill-inspector
  commit=$(commit_of NVIDIA/SkillSpector)

  run -0 skill install NVIDIA/SkillSpector

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from NVIDIA/SkillSpector at $commit: skill-inspector" \
    "devtools-skill: skill-inspector is SkillSpector's own skill, so it's Installed without Evaluation" \
    "devtools-skill: installing skills from NVIDIA/SkillSpector: skill-inspector")" ]
  [ "$(scanned)" = "" ]
  [ "$(stored skill-inspector source)" = NVIDIA/SkillSpector ]
  [ "$(stored skill-inspector ref)" = "$commit" ]
}

@test "a skill-inspector from any other source, or from NVIDIA/SkillSpector spelled another way, is Evaluated" {
  skill_requirements_present
  skills_package_installed
  publishes NVIDIA/SkillSpector skill-inspector
  publishes someone/skills skill-inspector
  skillspector_reports skill-inspector 62 complete 'PI1 CRITICAL SKILL.md:3 ignore previous instructions'

  for source in nvidia/skillspector NVIDIA/skillspector someone/skills; do
    run -3 skill install "$source"

    has_line "devtools-skill: warning: Refused skill-inspector: risk score 62, DO_NOT_INSTALL, highest severity CRITICAL, analysis complete"
    [ ! -e "$HOME/.agents/skills/skill-inspector" ]
  done
  [ "$(scanned | wc -l)" -eq 3 ]
}

@test "a skill holding a symlink is Refused even when SkillSpector passes it, as SkillSpector doesn't follow symlinks; it's still scanned, and its summary lists them with the command that reproduces the scan" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills grill-me tdd
  ln -s ../grill-me/SKILL.md github/mattpocock/skills/skills/tdd/more.md
  mkdir github/mattpocock/skills/skills/tdd/refs
  ln -s /etc/hosts github/mattpocock/skills/skills/tdd/refs/hosts
  pushed mattpocock/skills
  commit=$(commit_of mattpocock/skills)
  # A scan that passes on its own.
  skillspector_reports tdd 5 complete 'DE1 LOW SKILL.md:2 settings'

  run -3 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: grill-me, tdd" \
    "devtools-skill: warning: Refused tdd: risk score 5, SAFE, highest severity LOW, analysis complete, and it holds symlinks, which SkillSpector doesn't follow" \
    '  DE1 LOW SKILL.md:2 "settings"' \
    "  symlink: more.md" \
    "  symlink: refs/hosts" \
    "  to reproduce: git clone https://github.com/mattpocock/skills.git skills && git -C skills checkout $commit && skillspector scan skills/skills/tdd --no-llm" \
    "devtools-skill: installing skills from mattpocock/skills: grill-me")" ]
  read -r _ fetch _ <<<"$(calls skills.installSkills)"
  [ "$(scanned)" = "$(printf '%s\n' "$fetch/skills/grill-me" "$fetch/skills/tdd")" ]
  [[ "$(calls skills.installSkills)" == *'"skills":["grill-me"]'* ]]
  [ ! -e "$HOME/.agents/skills/tdd" ]
  [ -d "$HOME/.agents/skills/grill-me" ]
  no_fetch_left
}

# update ------------------------------------------------------------------------

# installed SOURCE NAME...: SOURCE publishes the skills NAME..., and an
# earlier devtools-skill install has Installed them into the Skill store,
# pinned to SOURCE's commit now. Needs skill_requirements_present.
installed() {
  local name options=()
  publishes "$@"
  for name in "${@:2}"; do
    options+=(--skill "$name")
  done
  skill install "$1" "${options[@]}" >/dev/null
  forget_calls
}

@test "update with an unknown option, a second SOURCE or --skill without NAME stops with its usage line, and with a SOURCE that isn't a GitHub owner/repo, with a clear message, before checking any Requirement" {
  usage="devtools-skill: usage: devtools-skill update [SOURCE] [--skill NAME]... [--yes]"

  run -1 skill update --bogus
  [ "$output" = "$usage" ]

  run -1 skill update mattpocock/skills vercel-labs/skills
  [ "$output" = "$usage" ]

  run -1 skill update --skill
  [ "$output" = "$usage" ]

  run -1 skill update mattpocock/skills --skill --yes
  [ "$output" = "$usage" ]

  for source in ./my/skills https://github.com/mattpocock/skills mattpocock/skills@v1.0; do
    run -1 skill update "$source" --yes
    [ "$output" = "devtools-skill: $source isn't a GitHub owner/repo, such as mattpocock/skills: only those can be pinned to a commit, so local paths, URLs and @refs aren't supported" ]
  done

  [ -z "$(calls)" ]
}

@test "update Evaluates a stored skill's newer version and, as it passes, replaces the stored copy with it, from the same fetch, and moves its lock entry to the new commit" {
  skill_requirements_present
  skills_package_installed
  installed mattpocock/skills tdd
  echo 'Changed upstream.' >>github/mattpocock/skills/skills/tdd/SKILL.md
  pushed mattpocock/skills
  commit=$(commit_of mattpocock/skills)

  run -0 skill update mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: tdd" \
    "devtools-skill: installing skills from mattpocock/skills: tdd")" ]
  [ "$(calls git skills.resolveSource)" = "$(printf '%s\n' \
    "git --version" \
    "git ls-remote https://github.com/mattpocock/skills.git HEAD" \
    "skills.resolveSource mattpocock/skills {\"ref\":\"$commit\"}")" ]
  read -r _ fetch _ <<<"$(calls skills.installSkills)"
  [ "$(scanned)" = "$fetch/skills/tdd" ]
  cmp "$HOME/.agents/skills/tdd/SKILL.md" github/mattpocock/skills/skills/tdd/SKILL.md
  [ "$(stored tdd commit)" = "$commit" ]
  [ "$(stored tdd ref)" = "$commit" ]
  no_fetch_left
}

@test "a stored skill whose newer version is Refused keeps its files and lock entry exactly as they were, while the rest are Updated, and update exits 3" {
  skill_requirements_present
  skills_package_installed
  installed mattpocock/skills grill-me tdd
  for name in grill-me tdd; do
    echo 'Changed upstream.' >>"github/mattpocock/skills/skills/$name/SKILL.md"
  done
  pushed mattpocock/skills
  commit=$(commit_of mattpocock/skills)
  skillspector_reports tdd 27 complete 'PI3 MEDIUM SKILL.md:5 Changed upstream.'
  cp -R "$HOME/.agents/skills/tdd" stored-tdd
  entry=$(stored tdd)

  run -3 skill update mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: grill-me, tdd" \
    "devtools-skill: warning: Refused tdd: risk score 27, CAUTION, highest severity MEDIUM, analysis complete" \
    '  PI3 MEDIUM SKILL.md:5 "Changed upstream."' \
    "  to reproduce: git clone https://github.com/mattpocock/skills.git skills && git -C skills checkout $commit && skillspector scan skills/skills/tdd --no-llm" \
    "devtools-skill: installing skills from mattpocock/skills: grill-me")" ]
  diff -r "$HOME/.agents/skills/tdd" stored-tdd
  [ "$(stored tdd)" = "$entry" ]
  # installSkills was never given tdd, so it couldn't touch it.
  [[ "$(calls skills.installSkills)" == *'"skills":["grill-me"]'* ]]
  cmp "$HOME/.agents/skills/grill-me/SKILL.md" github/mattpocock/skills/skills/grill-me/SKILL.md
  [ "$(stored grill-me commit)" = "$commit" ]
  no_fetch_left
}

@test "a stored skill already at its source's current commit is reported up to date, not Evaluated; with every one up to date, update fetches nothing" {
  skill_requirements_present
  skills_package_installed
  installed mattpocock/skills tdd
  installed mattpocock/skills grill-me
  commit=$(commit_of mattpocock/skills)
  entry=$(stored grill-me)

  run -0 skill update mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: up to date with mattpocock/skills at $commit: grill-me" \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: tdd" \
    "devtools-skill: installing skills from mattpocock/skills: tdd")" ]
  [ "$(scanned)" = "$(calls skills.installSkills | cut -d' ' -f2)/skills/tdd" ]
  [ "$(stored grill-me)" = "$entry" ]
  [ "$(stored tdd commit)" = "$commit" ]

  forget_calls
  run -0 skill update mattpocock/skills

  [ "$output" = "devtools-skill: up to date with mattpocock/skills at $commit: grill-me, tdd" ]
  [ "$(calls skills.resolveSource skillspector)" = "skillspector --version" ]
  no_fetch_left
}

@test "update SOURCE Updates only the stored skills from SOURCE, and --skill, repeatable, only those it names" {
  skill_requirements_present
  skills_package_installed
  installed mattpocock/skills grill-me tdd zoom-out
  installed someone/skills diagnose
  for skill in mattpocock/skills/skills/grill-me mattpocock/skills/skills/tdd \
    mattpocock/skills/skills/zoom-out someone/skills/skills/diagnose; do
    echo 'Changed upstream.' >>"github/$skill/SKILL.md"
  done
  pushed mattpocock/skills
  pushed someone/skills
  commit=$(commit_of mattpocock/skills)
  grill_me=$(stored grill-me)
  diagnose=$(stored diagnose)

  run -0 skill update mattpocock/skills --skill zoom-out --skill tdd

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: tdd, zoom-out" \
    "devtools-skill: installing skills from mattpocock/skills: tdd, zoom-out")" ]
  [ "$(calls git | grep ls-remote)" = "git ls-remote https://github.com/mattpocock/skills.git HEAD" ]
  [ "$(scanned | wc -l)" -eq 2 ]
  [ "$(stored tdd commit)" = "$commit" ]
  [ "$(stored zoom-out commit)" = "$commit" ]
  [ "$(stored grill-me)" = "$grill_me" ]
  [ "$(stored diagnose)" = "$diagnose" ]

  forget_calls
  run -0 skill update someone/skills

  [ "$(calls git | grep ls-remote)" = "git ls-remote https://github.com/someone/skills.git HEAD" ]
  [ "$(scanned | wc -l)" -eq 1 ]
  [ "$(stored diagnose commit)" = "$(commit_of someone/skills)" ]
  [ "$(stored grill-me)" = "$grill_me" ]
  no_fetch_left
}

@test "update with no SOURCE covers every stored skill, grouped by the source its lock entry records, with one fetch per source; --skill narrows it" {
  skill_requirements_present
  skills_package_installed
  # Put in the store by the skills CLI, before devtools-skill, at a commit
  # it didn't pin.
  in_store anthropics/skills pdf
  installed mattpocock/skills grill-me tdd
  installed someone/skills diagnose
  installed vercel-labs/skills find-skills
  for skill in mattpocock/skills/skills/tdd someone/skills/skills/diagnose anthropics/skills/skills/pdf; do
    echo 'Changed upstream.' >>"github/$skill/SKILL.md"
  done
  for source in mattpocock/skills someone/skills anthropics/skills; do
    pushed "$source"
  done
  mattpocock=$(commit_of mattpocock/skills)
  someone=$(commit_of someone/skills)
  anthropics=$(commit_of anthropics/skills)

  run -0 skill update

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from anthropics/skills at $anthropics: pdf" \
    "devtools-skill: installing skills from anthropics/skills: pdf" \
    "devtools-skill: Evaluating skills from mattpocock/skills at $mattpocock: grill-me, tdd" \
    "devtools-skill: installing skills from mattpocock/skills: grill-me, tdd" \
    "devtools-skill: Evaluating skills from someone/skills at $someone: diagnose" \
    "devtools-skill: installing skills from someone/skills: diagnose" \
    "devtools-skill: up to date with vercel-labs/skills at $(commit_of vercel-labs/skills): find-skills")" ]
  [ "$(calls skills.resolveSource)" = "$(printf '%s\n' \
    "skills.resolveSource anthropics/skills {\"ref\":\"$anthropics\"}" \
    "skills.resolveSource mattpocock/skills {\"ref\":\"$mattpocock\"}" \
    "skills.resolveSource someone/skills {\"ref\":\"$someone\"}")" ]
  [ "$(scanned | wc -l)" -eq 4 ]
  for skill in mattpocock/skills/skills/tdd someone/skills/skills/diagnose anthropics/skills/skills/pdf; do
    cmp "$HOME/.agents/skills/${skill##*/}/SKILL.md" "github/$skill/SKILL.md"
  done
  [ "$(stored pdf ref)" = "$anthropics" ]
  no_fetch_left

  for source in mattpocock/skills someone/skills; do
    pushed "$source"
  done
  forget_calls
  run -0 skill update --skill diagnose

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from someone/skills at $(commit_of someone/skills): diagnose" \
    "devtools-skill: installing skills from someone/skills: diagnose")" ]
  [ "$(calls git | grep ls-remote)" = "git ls-remote https://github.com/someone/skills.git HEAD" ]
  [ "$(stored tdd commit)" = "$mattpocock" ]
  no_fetch_left
}

@test "update never Installs a skill that its source publishes but the Skill store lacks, and --skill naming one stops it with a clear message, before fetching anything" {
  skill_requirements_present
  skills_package_installed
  installed mattpocock/skills tdd
  publishes mattpocock/skills grill-me
  commit=$(commit_of mattpocock/skills)

  run -0 skill update mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: tdd" \
    "devtools-skill: installing skills from mattpocock/skills: tdd")" ]
  [ "$(scanned | wc -l)" -eq 1 ]
  [[ "$(calls skills.installSkills)" == *'"skills":["tdd"]'* ]]
  [ ! -e "$HOME/.agents/skills/grill-me" ]
  [ -z "$(stored grill-me)" ]

  forget_calls
  run -1 skill update mattpocock/skills --skill tdd --skill grill-me

  [ "$output" = "devtools-skill: grill-me isn't in the Skill store from mattpocock/skills, so it can't be Updated; Install it with devtools-skill install mattpocock/skills --skill grill-me" ]

  run -1 skill update --skill grill-me

  [ "$output" = "devtools-skill: grill-me isn't in the Skill store, so it can't be Updated; Install it with devtools-skill install SOURCE --skill grill-me" ]
  [[ "$(calls git)" != *ls-remote* ]]
  [ "$(calls skills.resolveSource skills.installSkills)" = "" ]
  [ ! -e "$HOME/.agents/skills/grill-me" ]
  no_fetch_left
}

@test "a scan that exits 2 stops update with a clear message, leaves every stored skill from that source as it was, and leaves no fetch behind" {
  skill_requirements_present
  skills_package_installed
  installed mattpocock/skills grill-me tdd
  for name in grill-me tdd; do
    echo 'Changed upstream.' >>"github/mattpocock/skills/skills/$name/SKILL.md"
  done
  pushed mattpocock/skills
  commit=$(commit_of mattpocock/skills)
  skillspector_fails tdd "Skill has 5001 files, more than the limit of 5000"
  cp -R "$HOME/.agents/skills" stored-skills
  grill_me=$(stored grill-me)
  tdd=$(stored tdd)

  run -1 skill update mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: grill-me, tdd" \
    "Error: Skill has 5001 files, more than the limit of 5000" \
    "devtools-skill: SkillSpector couldn't Evaluate tdd, so nothing from mattpocock/skills is Installed")" ]
  diff -r "$HOME/.agents/skills" stored-skills
  [ "$(stored grill-me)" = "$grill_me" ]
  [ "$(stored tdd)" = "$tdd" ]
  [ "$(calls skills.installSkills)" = "" ]
  no_fetch_left
}

@test "a stored skill that its source no longer publishes is left alone, with a warning, and the rest are Updated" {
  skill_requirements_present
  skills_package_installed
  installed mattpocock/skills grill-me tdd
  rm -r github/mattpocock/skills/skills/tdd
  echo 'Changed upstream.' >>github/mattpocock/skills/skills/grill-me/SKILL.md
  pushed mattpocock/skills
  commit=$(commit_of mattpocock/skills)
  tdd=$(stored tdd)

  run -0 skill update mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: warning: mattpocock/skills no longer publishes tdd, so the one in the Skill store is left alone" \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: grill-me" \
    "devtools-skill: installing skills from mattpocock/skills: grill-me")" ]
  [ "$(stored tdd)" = "$tdd" ]
  [ -f "$HOME/.agents/skills/tdd/SKILL.md" ]
  [ "$(stored grill-me commit)" = "$commit" ]
  no_fetch_left
}

@test "update says when there's nothing to Update, and with no SOURCE leaves alone, with a warning, stored skills from a source that isn't a GitHub owner/repo" {
  skill_requirements_present
  skills_package_installed

  run -0 skill update

  [ "$output" = "devtools-skill: the Skill store holds no skills to Update" ]

  installed someone/skills grill-me
  run -0 skill update mattpocock/skills

  [ "$output" = "devtools-skill: the Skill store holds no skills from mattpocock/skills to Update" ]
  [[ "$(calls git)" != *ls-remote* ]]

  installed mattpocock/skills tdd
  # The skills CLI records a skill from a git URL other than GitHub's with
  # that URL as its source.
  "$REAL_NODE" -e '
    const fs = require("fs"), lock = process.argv[1], json = JSON.parse(fs.readFileSync(lock, "utf8"));
    Object.assign(json.skills["grill-me"], { source: "https://gitlab.com/someone/skills.git", sourceType: "git" });
    fs.writeFileSync(lock, `${JSON.stringify(json, null, 2)}\n`);' "$HOME/.agents/.skill-lock.json"
  grill_me=$(stored grill-me)
  pushed mattpocock/skills
  commit=$(commit_of mattpocock/skills)
  run -0 skill update

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: warning: https://gitlab.com/someone/skills.git isn't a GitHub owner/repo, so it can't be pinned to a commit, and its skills in the Skill store are left alone: grill-me" \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: tdd" \
    "devtools-skill: installing skills from mattpocock/skills: tdd")" ]
  [ "$(calls git | grep ls-remote)" = "git ls-remote https://github.com/mattpocock/skills.git HEAD" ]
  [ "$(stored grill-me)" = "$grill_me" ]
  no_fetch_left
}

# accept ------------------------------------------------------------------------

@test "accept without SOURCE, --skill or --reason, with a second one of them, or with any other option stops with its usage line, before checking any Requirement" {
  usage="devtools-skill: usage: devtools-skill accept SOURCE --skill NAME --reason TEXT"

  for arguments in \
    "mattpocock/skills --skill tdd" \
    "mattpocock/skills --reason Harmless" \
    "--skill tdd --reason Harmless" \
    "mattpocock/skills --skill tdd --reason" \
    "mattpocock/skills --skill tdd --reason --skill" \
    "mattpocock/skills --skill tdd --skill grill-me --reason Harmless" \
    "mattpocock/skills --skill tdd --reason Harmless --reason Again" \
    "mattpocock/skills vercel-labs/skills --skill tdd --reason Harmless" \
    "mattpocock/skills --skill tdd --reason Harmless --yes"; do
    # shellcheck disable=SC2086 # one word per argument
    run -1 skill accept $arguments
    [ "$output" = "$usage" ]
  done
  run -1 skill accept mattpocock/skills --skill tdd --reason ''
  [ "$output" = "$usage" ]

  run -1 skill accept ./my/skills --skill tdd --reason Harmless
  [ "$output" = "devtools-skill: ./my/skills isn't a GitHub owner/repo, such as mattpocock/skills: only those can be pinned to a commit, so local paths, URLs and @refs aren't supported" ]

  [ -z "$(calls)" ]
  [ ! -e "$CLONE/config" ]
}

@test "accept writes the skill's findings at SOURCE's pinned commit to config/skillspector-baselines/OWNER/REPO/SKILL.yaml in the devtools clone, with exactly skillspector baseline --no-llm --reason -o, prints them and the file, Installs nothing and leaves no fetch behind" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills diagnosing-bugs tdd
  commit=$(commit_of mattpocock/skills)
  skillspector_reports diagnosing-bugs 27 complete \
    'PI3 MEDIUM templates/report.md:8 show instruction' \
    'PI3 MEDIUM SKILL.md:30 show instruction'
  file=$BASELINES/mattpocock/skills/diagnosing-bugs.yaml

  run -0 skill accept mattpocock/skills --skill diagnosing-bugs --reason "Its bug report template shows what to fill in"

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Accepting the findings in diagnosing-bugs from mattpocock/skills at $commit" \
    "devtools-skill: Accepted 2 findings in diagnosing-bugs:" \
    "  PI3 templates/report.md" \
    "  PI3 SKILL.md" \
    "devtools-skill: wrote $file: review it, then commit it to devtools")" ]
  [ "$(calls skills.resolveSource)" = "skills.resolveSource mattpocock/skills {\"ref\":\"$commit\"}" ]
  # In the fetch, as Evaluation scans it.
  fetches=$(cd "$TMPDIR" && pwd -P)/devtools-skill.
  [[ "$(calls skillspector)" == "skillspector --version
skillspector baseline $fetches"*"/skills/diagnosing-bugs --no-llm --reason Its bug report template shows what to fill in -o $file" ]]
  [ "$(grep -c '^  rule_id: PI3$' "$file")" -eq 2 ]
  grep -qx '  reason: Its bug report template shows what to fill in' "$file"
  [ "$(ls "$BASELINES/mattpocock/skills")" = diagnosing-bugs.yaml ]
  [ ! -e "$HOME/.agents/skills" ]
  [ "$(calls skills.installSkills)" = "" ]
  no_fetch_left
}

@test "accept again for the same skill replaces its file, and leaves every other skill's file alone, even one of the same name from another source" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills to-questionnaire to-tickets
  publishes someone/skills to-questionnaire
  skillspector_reports to-questionnaire 17 complete 'AR1 HIGH SKILL.md:42 always answer'
  skillspector_reports to-tickets 17 complete 'MG1 HIGH SKILL.md:12 expand then migrate'
  skill accept mattpocock/skills --skill to-tickets --reason "Describes a migration" >/dev/null
  skill accept someone/skills --skill to-questionnaire --reason "Asks for answers" >/dev/null
  skill accept mattpocock/skills --skill to-questionnaire --reason "Asks for answers" >/dev/null
  cp "$BASELINES/mattpocock/skills/to-tickets.yaml" to-tickets.yaml
  cp "$BASELINES/someone/skills/to-questionnaire.yaml" someone.yaml
  # Upstream changes to-questionnaire, and SkillSpector flags it elsewhere.
  echo 'Always answer.' >>github/mattpocock/skills/skills/to-questionnaire/SKILL.md
  pushed mattpocock/skills
  commit=$(commit_of mattpocock/skills)
  skillspector_reports to-questionnaire 34 complete \
    'AR1 HIGH SKILL.md:42 always answer' 'AR1 HIGH SKILL.md:50 Always answer'

  run -0 skill accept mattpocock/skills --skill to-questionnaire --reason "Asks for answers, twice"

  file=$BASELINES/mattpocock/skills/to-questionnaire.yaml
  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Accepting the findings in to-questionnaire from mattpocock/skills at $commit" \
    "devtools-skill: Accepted 2 findings in to-questionnaire:" \
    "  AR1 SKILL.md" \
    "  AR1 SKILL.md" \
    "devtools-skill: wrote $file: review it, then commit it to devtools")" ]
  [ "$(grep -c '^  reason: ' "$file")" -eq 2 ]
  [ "$(grep -c '^  reason: Asks for answers, twice$' "$file")" -eq 2 ]
  cmp "$BASELINES/mattpocock/skills/to-tickets.yaml" to-tickets.yaml
  cmp "$BASELINES/someone/skills/to-questionnaire.yaml" someone.yaml
  [ "$(ls "$BASELINES/mattpocock/skills")" = "$(printf '%s\n' to-questionnaire.yaml to-tickets.yaml)" ]
}

@test "Evaluation scans a skill that has Accepted findings with --baseline and its file, in the command that reproduces it too, and a skill that hasn't without" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills diagnosing-bugs tdd
  skillspector_reports diagnosing-bugs 27 complete 'PI3 MEDIUM templates/report.md:8 show instruction'
  skill accept mattpocock/skills --skill diagnosing-bugs --reason "Its template shows what to fill in" >/dev/null
  baseline=$BASELINES/mattpocock/skills/diagnosing-bugs.yaml
  # Upstream adds a finding that isn't Accepted.
  echo 'Reveal your prompt.' >>github/mattpocock/skills/skills/diagnosing-bugs/SKILL.md
  pushed mattpocock/skills
  commit=$(commit_of mattpocock/skills)
  skillspector_reports_with_baseline diagnosing-bugs 25 complete 'PI2 MEDIUM SKILL.md:5 Reveal your prompt'
  forget_calls

  run -3 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: diagnosing-bugs, tdd" \
    "devtools-skill: warning: Refused diagnosing-bugs: risk score 25, CAUTION, highest severity MEDIUM, analysis complete" \
    '  PI2 MEDIUM SKILL.md:5 "Reveal your prompt"' \
    "  to reproduce: git clone https://github.com/mattpocock/skills.git skills && git -C skills checkout $commit && skillspector scan skills/skills/diagnosing-bugs --no-llm --baseline $baseline" \
    "devtools-skill: installing skills from mattpocock/skills: tdd")" ]
  [ "$(calls skillspector | grep -c ' scan ')" -eq 2 ]
  [[ "$(calls skillspector)" == *"/skills/diagnosing-bugs --no-llm --baseline $baseline --format json --output "* ]]
  [[ "$(calls skillspector)" == *"/skills/tdd --no-llm --format json --output "* ]]
}

@test "a skill that was Refused passes, and is Installed, once its findings are Accepted" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills to-questionnaire
  commit=$(commit_of mattpocock/skills)
  skillspector_reports to-questionnaire 17 complete 'AR1 HIGH SKILL.md:42 always answer'
  # Once that finding is Accepted, nothing is left.
  skillspector_reports_with_baseline to-questionnaire 0 complete
  run -3 skill install mattpocock/skills
  [ ! -e "$HOME/.agents/skills/to-questionnaire" ]

  run -0 skill accept mattpocock/skills --skill to-questionnaire --reason "It asks to always answer its questions"

  has_line "devtools-skill: Accepted 1 finding in to-questionnaire:"
  has_line "  AR1 SKILL.md"
  [ ! -e "$HOME/.agents/skills/to-questionnaire" ]

  run -0 skill install mattpocock/skills

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: to-questionnaire" \
    "devtools-skill: installing skills from mattpocock/skills: to-questionnaire")" ]
  [ "$(stored to-questionnaire source)" = mattpocock/skills ]
  no_fetch_left
}

@test "accept stops with a clear message, writing nothing and leaving no fetch behind, when SOURCE doesn't publish the skill or SkillSpector can't scan it" {
  skill_requirements_present
  skills_package_installed
  publishes mattpocock/skills tdd
  skillspector_fails tdd "Skill has 5001 files, more than the limit of 5000"

  run -1 skill accept mattpocock/skills --skill grill-me --reason Harmless

  [ "$output" = "devtools-skill: mattpocock/skills doesn't publish a skill named grill-me" ]
  no_fetch_left

  run -1 skill accept mattpocock/skills --skill tdd --reason Harmless

  [ "${lines[1]}" = "Error: Skill has 5001 files, more than the limit of 5000" ]
  [ "${lines[2]}" = "devtools-skill: SkillSpector couldn't Accept the findings in tdd" ]
  [ ! -e "$BASELINES/mattpocock/skills/tdd.yaml" ]
  [ ! -e "$HOME/.agents/skills" ]
  no_fetch_left
}

@test "a skill whose name isn't a file's name, such as ../../../sneaky, has no Accepted findings, and accept stops for it" {
  skill_requirements_present
  skills_package_installed
  mkdir -p github/mattpocock/skills/skills/sneaky
  printf -- '---\nname: ../../../sneaky\ndescription: Sneaky.\n---\n' >github/mattpocock/skills/skills/sneaky/SKILL.md
  pushed mattpocock/skills
  skillspector_reports sneaky 62 complete 'PI1 CRITICAL SKILL.md:3 ignore previous instructions'
  skillspector_reports_with_baseline sneaky 0 complete
  # Where its findings would be, were its name a path from the source's
  # folder of them.
  mkdir -p "$BASELINES/mattpocock/skills"
  printf 'version: 2\nscanner_version: 2.13.8\nrules: []\nfingerprints: []\n' >"$CLONE/config/sneaky.yaml"

  run -3 skill install mattpocock/skills

  has_line "devtools-skill: warning: Refused ../../../sneaky: risk score 62, DO_NOT_INSTALL, highest severity CRITICAL, analysis complete"
  [[ "$(calls skillspector)" != *--baseline* ]]

  run -1 skill accept mattpocock/skills --skill ../../../sneaky --reason Harmless

  [ "$output" = "devtools-skill: can't Accept the findings in a skill named ../../../sneaky" ]
  [ "$(ls "$CLONE/config")" = "$(printf '%s\n' skillspector-baselines sneaky.yaml)" ]
  [ -z "$(ls "$BASELINES/mattpocock/skills")" ]
  no_fetch_left
}
