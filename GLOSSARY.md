# devtools

A personal collection of developer tools that prepare machines and repositories for work. Nothing a tool needs is assumed to be installed.

## Language

### Tools

**Tool**:
Something this repository provides for the user to run. Installation scripts and environment setup are kinds of **Tool**, not separate concepts.
_Avoid_: Script, utility, command

**Bootstrap**:
The **Tool** that prepares a **Target repo** for agent-assisted work: it **Installs** skills into the **Skill store**, **Links** them into the **Target repo**, and runs the skills' setup there.
_Avoid_: Init, setup (setup is a step inside **Bootstrap**, not the whole of it)

**Target repo**:
The repository a **Tool** acts on: the one the user names, or the current one when they don't.
_Avoid_: Project, workspace

### What tools need and produce

**Requirement**:
Third-party software a **Tool** needs. It is present when it can be found on the user's `PATH` at or above its required version; otherwise the **Tool** installs it.
_Avoid_: Dependency, prerequisite

**Configuration**:
Files a **Tool** puts in place to shape the user's environment, such as additions to their shell startup.
_Avoid_: Settings, dotfiles

**Skill store**:
The one shared location in the user's home directory that holds installed agent skills. A **Target repo** **Links** to skills in it instead of keeping its own copies.
_Avoid_: Global install, skills cache

**Skill source**:
A published collection of skills that the **Bootstrap** **Installs** into the **Skill store** and **Links** into each **Target repo**. Only skills from a **Skill source** are linked, even if the **Skill store** holds others.
_Avoid_: Pack, registry, skills repo

### Install and Link

**Install**:
Put software on the machine: a **Requirement**, this repository's **Tools** onto the user's command path, or skills into the **Skill store**. Always machine-level.
_Avoid_: Link (for machine-level work)

**Link**:
Make a skill in the **Skill store** visible in a **Target repo**, without copying it. Always repo-level.
_Avoid_: Install (for repo-level work), add, copy
