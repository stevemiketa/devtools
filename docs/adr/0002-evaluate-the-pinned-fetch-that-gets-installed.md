# Skills are Evaluated from the one pinned fetch they are Installed from

Every skill is Evaluated with SkillSpector before it enters the Skill store, and the bytes scanned must be the bytes Installed. So `devtools-skill` resolves a source to one commit, fetches it once through the `skills` package's JS API (`resolveSource` with that commit as `ref`), scans each skill's folder in that fetch with `skillspector scan --no-llm`, Installs the passing skills from the same fetch (`installSkills`), and deletes the fetch. A Refused skill exists only in that temporary fetch and never reaches a folder an agent reads.

## Considered Options

- **Scan the remote GitHub link** (`skillspector scan https://github.com/O/R/tree/<ref>/<dir>`), to avoid downloading an unverified skill: dropped, because SkillSpector clones the link into its own temp folder anyway, accepts only a branch or tag there (not a commit), and doesn't report which commit it saw. The scanned and Installed bytes would come from separate fetches tied together only by checking the branch before and after.
- **Find skills from GitHub's file listing** instead of fetching: dropped, because only the `skills` CLI's discovery rules know which `SKILL.md` folders are skills. `NVIDIA/SkillSpector` holds 34 `SKILL.md` files, 33 of them malicious test fixtures the CLI rightly ignores.
- **Install into a throwaway HOME, scan that, then Install again at the same commit**: works with the CLI alone, but fetches twice and puts an unverified copy on disk.
- **Install, scan the stored copy, remove it if Refused**: a run killed between Install and removal leaves an unscanned skill in the store, and the Bootstrap never revisits stored skills.
- **SkillSpector from Homebrew**, like every other Requirement: Homebrew has no prebuilt `skillspector` for Intel macOS (or Intel Homebrew under Rosetta), where installing it compiles Rust, LLVM, GCC and Python from source. SkillSpector comes from uv instead (`uv tool install skillspector==<version>`), pinned exactly, with prebuilt packages on every supported platform.

## Consequences

- Skills are Installed pinned to a commit, and `npx skills update -g` leaves pinned skills alone, so Updating goes through `devtools-skill update`, which Evaluates the new version first.
- devtools depends on the `skills` package's JS API (semver-stable, per its docs), not only its CLI.
- Accepted findings are exact SkillSpector fingerprints, one baseline file per skill under `config/skillspector-baselines/<owner>/<repo>/<skill>.yaml`, because a fingerprint entry doesn't record which skill it belongs to. They are tied to the pinned SkillSpector version, so bumping it makes every Accepted finding count again until it is reviewed.
- A skill holding a symlink is Refused, whatever SkillSpector finds in it: SkillSpector doesn't follow symlinks, but `installSkills` copies what a link inside the fetch points at, so the bytes Installed wouldn't be the bytes scanned. It is still scanned, so its Refusal reports the same summary and reproduce command as any other, and `installSkills` is given `symlinks: 'reject'` as a backstop.
- SkillSpector's own skill, `skill-inspector` from `NVIDIA/SkillSpector`, is the one skill Installed without Evaluation, matched by source and name together.
- A skill put in the store around devtools (`npx skills add -g`) is not Evaluated.
