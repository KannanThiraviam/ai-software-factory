# Running the personal pipeline on macOS

Short answer to the two questions behind this doc: **yes, PowerShell runs
on macOS** (it's cross-platform since PowerShell 6), and **yes, the same
skill files are used by both Claude Code and Codex** on Mac too — on both
platforms the user-level copies are links back to this repo's files, not
separate copies, so editing a skill here is reflected everywhere
immediately, with no re-sync needed. A re-sync is only needed when a
brand-new skill folder is added.

This covers the **personal pipeline** (Claude Code + Codex, plan →
review → implement → review → merge) and the shared skill-sync
mechanism — the part of this repo that's actually portable between
machines and people. It does not cover the **work pipeline**
(`scripts/work/*`, `docs/work-setup.md`): the scheduler requires Windows and separately provisioned organization integrations.

## 1. Install PowerShell 7+

```bash
brew install powershell
pwsh --version   # confirm it's 7.3 or later
```

Everywhere the Windows instructions say `pwsh -File scripts/...`, run the
exact same command on Mac, from a regular terminal (zsh/bash) — not
Windows PowerShell (`powershell.exe`), which doesn't exist on Mac at all.
`pwsh` is the correct executable name on every platform PowerShell runs on.

## 2. Install Claude Code and Codex CLIs

Same as any platform — follow each tool's own macOS installation
instructions. Confirm both are on `PATH` and authenticated:

```bash
claude --version
codex --version
```

## 3. Link the shared skills

```bash
pwsh -File scripts/sync-user-skills.ps1
pwsh -File scripts/sync-user-skills.ps1 -Check
```

What actually happens differs by platform, but the *result* is identical:

- **Windows**: `New-Item -ItemType Junction` (an NTFS junction).
- **macOS/Linux**: `New-Item -ItemType SymbolicLink` (a real POSIX
  symlink) — this is what changed to make this script work here; it
  previously only knew about Junctions, which don't exist on macOS.
  PowerShell picks the right one automatically via the `$IsWindows` /
  `$IsMacOS` automatic variables — no flag to pass, no manual choice.

Either way, `~/.claude/skills/<name>`, `~/.codex/skills/<name>`, and
`~/.agents/skills/<name>` all point at the *same* file in this repo's
`skills/<name>/`. Editing `SKILL.md` here changes what Claude Code and
Codex both see, immediately — that's the direct answer to "does this
project auto-install skills, and is it the same skill for both": yes,
and yes, because it's one file linked three ways, not three copies that
could drift apart. A link creation doesn't need admin/sudo on either
platform (regular symlinks on macOS, junctions on Windows are both
unprivileged operations).

The one case that needs a re-run: adding a **brand-new** skill folder
under `skills/`. It has no link yet anywhere, so `sync-user-skills.ps1`
needs to run once to create one. Editing an *existing* skill's content
needs nothing further — the link was already there.

## 4. Run a personal plan review

Identical command, same script, same behavior as Windows:

```bash
pwsh -File scripts/review-local-plan.ps1 -Plan docs/plans/your-plan.md
```

This script was already OS-agnostic (temp directories, `claude --print`
invocation) — nothing needed changing here.

## 5. What's not done yet for Mac

- **Persistent unattended scheduling** for the personal pipeline's 5-
  minute-style check-in loop isn't built for either platform yet (see
  the design doc's note that `/loop` and cloud scheduled tasks don't
  actually cover this — a persistent local runner is still a builder
  task). On Windows that would be Task Scheduler; on macOS the
  equivalent is `launchd` (a `.plist` in
  `~/Library/LaunchAgents/`, loaded with `launchctl load`) — a different
  mechanism, not yet implemented, not just a flag away from the Windows
  scheduler script.
- Nothing else in the personal pipeline or skill-sync mechanism is
  Windows-specific; everything in this doc is the complete list of what
  needed changing for Mac.
