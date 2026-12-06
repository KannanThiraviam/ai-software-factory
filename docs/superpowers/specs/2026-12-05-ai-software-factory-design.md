# AI Software Factory — Work & Personal Engineering Automation

## Intent and why

Today, turning a backlog item into shipped code means the operator is
hands-on for every stage: reading the ticket, designing the change, writing
the code, testing it, and shepherding it to production. The goal of this
project is to flip that: AI agents carry requirements-gathering, design,
implementation, testing, and deployment through to a merge-ready state on
their own, and the human is pulled in only where a wrong guess would
actually matter — confirming requirements/design, breaking a genuine
deadlock between agents, and approving the final merge (and, later,
anything production-risky). The point is not "fewer humans" — it's
spending human time on upfront design instead of on grinding through
backlog implementation.

Two environments, two toolsets, one shape:

- **Work**: Jira-ticket-driven. GitHub Copilot (VS Code, models: Claude /
  Codex / Grok per org config) handles requirements/design conversation and
  acts as the local safety gate. Devin (cloud VM, Devin Web/Desktop only —
  no API access yet, no local mode yet) does the implementation.
- **Personal**: plan-driven (the operator writes or brainstorms the plan himself,
  as he does today). Claude Code and Codex run locally; Docker Desktop is
  available if stronger isolation is ever needed.

The work pipeline is fully specified below and should be built first. The
personal pipeline reuses the same shape and is specified here too, but is
a deliberate fast-follow — validate the pattern at work, then port it.

## Goals

- End-to-end automation from a ticket/request to a merge-ready PR, with
  the human involved only at: initial requirements/design confirmation,
  deadlock resolution, and final merge.
- Enforce safety/quality gates (git hooks, project skills, smoke tests)
  locally, before anything is considered done — because the cloud
  implementer (Devin) can't run them itself.
- Build the unattended monitoring/review loop on each tool's *real*
  scriptable interface (`copilot -p` headless mode; Claude Code's and
  Codex's own CLI exec modes) rather than a bespoke workaround.
- Keep escalations visible exactly where the operator already works — VS Code
  for work, the Claude Code/Codex session for personal — not a separate
  notification channel, unless he asks for one later.
- Bound the agent-to-agent review/fix loop so a stuck disagreement
  surfaces to the human instead of looping forever.

## Non-goals (this phase)

- Fully autonomous production deployment with no human approval. Final
  merge — and anything production-risky — stays a human action.
- A public-facing or multi-tenant factory (contrast with Strands
  Factory). This is single-user, trusted-input only: the operator's own Jira
  tickets and his own plans, never arbitrary external input.
- A continuously-running backlog daemon that picks its own next ticket.
  Intake stays request-driven — the operator points it at a specific ticket or
  plan — not something that grabs whatever's next on its own.
- Reimplementing what Devin, Copilot, Claude Code, or Codex already do
  natively. This orchestrates *between* existing products.

## Anti-goals (would be a failure even if "technically working")

- An agent approving or merging its own work.
- A broad-scope credential (a prod deploy key, an admin PAT) ending up
  inside the sandbox/container that executes agent-written commands.
  Automated steps get the minimum-scoped token they need (e.g. open PRs
  and comment; never push to protected branches, never touch prod).
- A silent infinite loop between two agents that never reaches the human.
- An escalation landing somewhere the operator doesn't actually check.

## Constraints

- Devin: no API access, no local mode (expected in future) — only Devin
  Web/Desktop, driven by Playwright browser automation. Playwright
  automation of SSO-authenticated internal sites has been used
  successfully before — but that was a different site, run interactively,
  not Devin specifically, and not from the unattended scheduled process.
  Per Codex's round-2 review: the pilot phase must include one run of
  the *exact* noninteractive command, Windows identity, and working
  directory the scheduler will actually use — an interactive test can
  pass while the scheduled process turns out to lack browser access or
  can't surface an escalation.
- "Copilot" means the literal GitHub Copilot product (VS Code extension
  and CLI), configured with Claude/Codex/Grok models — not Claude Code.
- `copilot -p` (headless mode) retaining the same Playwright/MCP/git tool
  access as interactive agent mode is **unverified** — the operator will test
  this and confirm before the work pipeline's unattended loop is built on
  it.
- Work-repo permissions for a Jira PAT are expected but not yet
  confirmed; broader permissions (e.g. standing up a webhook listener)
  are unconfirmed and likely unnecessary for the design below, which runs
  entirely from the operator's local machine.
- Personal side: Claude Code and Codex both have real non-interactive
  CLI modes (`claude -p`, `codex exec`) — no UI-automation workaround is
  needed there, unlike Devin.

## Approaches considered

**Overall shape** — three options were weighed:

1. *Native*: skills + git hooks only, worktree isolation, no new
   infrastructure. Fastest to stand up; isolation is shared with the
   host.
2. *Containerized factory*: Docker (or VM) per task, plus a custom
   coordinator process — closer to the browser-use.com and Strands
   Factory reference architectures. Real isolation and parallelism, but
   the coordinator, container lifecycle, and rollout/rollback machinery
   are all new, non-trivial builds.
3. **Hybrid, staged (chosen)**: build the native/lightweight version
   first, on real tickets, and graduate specific pieces to containers
   later only if a real need shows up (e.g. a personal project that
   needs a clean disposable environment). Avoids building infrastructure
   before the workflow itself is proven.

Most of approach (2)'s apparent complexity — see the Strands Factory
reference architecture reviewed during design — comes from problems this
project doesn't have: public/untrusted input (requiring a no-shell
credential runtime separate from the execution sandbox) and multi-tenant,
always-on session durability across many surfaces. Single-user, trusted
input, request-driven intake does not need that.

**Devin control**: no API available, so Playwright-driven browser
automation of Devin Web/Desktop was the only real option. Partially
de-risked — the general mechanism (Copilot driving Playwright against an
SSO-authenticated site) has been tested and works — but not yet proven
against Devin itself or from the unattended process; that's exactly what
the pilot phase below exists to confirm before the scheduler is built.

**The "Copilot" role**: confirmed to be the literal GitHub Copilot
product in VS Code, not Claude Code standing in for it. The unattended
loop is built on GitHub Copilot CLI's real headless mode (`copilot -p`,
with named `--agent` profiles). Per Codex's round-2 review: `copilot -p`
does **not** require blanket `--allow-all-tools` — GitHub documents
selective, scoped permissions for programmatic runs — so the design
below grants the headless loop only the specific tools each step needs,
not full tool access by default.

## Borrowed practices (from Strands Factory and other factory references)

Reviewing Strands Factory's reference architecture during design surfaced
a few practices worth adopting even at this project's much smaller scale,
beyond the staged-build and minimum-scope-credential points already
folded into the sections above:

- **Acceptance criteria per ticket, checked explicitly.** Strands keeps a
  `GOALS.md`-style checklist per task and has a critic agent verify
  against it before calling work done (example criterion: "every changed
  behaviour has a test that fails without the change — spot-check one").
  Here, the confirmed plan from the requirements/design conversation
  should produce a short explicit checklist, and Copilot's final gate
  check verifies against it directly — not just "tests pass," but "this
  specific thing the ticket asked for is actually true."
- **Role restriction enforced by credential scope, not convention.** The
  anti-goal about broad-scope tokens already rules out handing the
  sandbox a prod/admin credential. Strands goes further: their bot
  account literally cannot push to protected branches or merge — it can
  only open PRs from forks. The same should hold here: the PAT/token the
  automated loop uses to act on the implementer's behalf (commenting,
  pushing to the feature branch) should be scoped so it *cannot* push to
  main or merge, enforced by GitHub/Jira permissions, not left to the
  workflow simply never trying to.
- **A periodic audit summary, separate from live escalations.** Strands
  runs a daily job reviewing the agent's last 24 hours of activity,
  independent of the maintainer-approval gate on each PR. Add the
  equivalent here: a short rollup per ticket (or daily, if several are in
  flight) of what the unattended loop actually did — messages sent to
  Devin, review rounds run, whether/why it escalated — so the operator has
  visibility without needing to watch every 5-minute tick live.

What was deliberately *not* borrowed, and why, is covered under
"Approaches considered" above — the dual-runtime credential/execution
split and multi-surface durable sessions solve problems (public/untrusted
input, multi-tenant concurrent users) this project doesn't have.

## Pilot phase (required before automating)

Codex's review of this doc flagged that several pieces here are unproven
assumptions, not facts: the Playwright precedent was tested against a
different SSO site, not Devin specifically, and nothing has yet confirmed
that the escalation/resume experience actually works end to end. Before
building the 5-minute scheduler, run one approved test ticket manually
end to end and confirm, in order:

1. The chosen account/process can read Jira, open (and later resume) the
   actual Devin session, read a message, and send one reply.
2. A deliberately-triggered escalation actually surfaces as an actionable
   item in the VS Code Agents window — not just that the code path runs.
3. The same flow still behaves correctly after an expired SSO session and
   after VS Code itself has been restarted mid-flow.
4. Jira's deployment type (Cloud vs. Data Center) and the exact read-only
   auth method permitted are confirmed, not assumed.
5. A base-only update (main moves forward, no new head commit) is
   exercised specifically: confirm the gate re-tests the *proposed merge
   result* for the new (head, base) pair, not just the head commit in
   isolation.

Only once this pilot ticket has gone through cleanly — on demand, the operator
triggering each check himself — does it make sense to turn on the
unattended 5-minute polling loop. This also applies on the personal side:
start with one local command that runs the reviewer when there's a new
diff, before relying on any unattended scheduling there either.

Separately, before building Playwright-based delivery of review comments
into Devin's session, check whether Devin's own GitHub integration
already picks up PR review comments from a recognized identity
(https://docs.devin.ai/integrations/gh). If it does, use that path for
review feedback and fixes, and reserve Playwright for the things GitHub
can't carry — pre-PR questions or session actions still confined to
Devin's own UI. This could remove a meaningful slice of the Playwright
surface rather than scripting every round-trip through the browser.

## Decided design

### Work pipeline

```
The operator → Copilot (VS Code, agent mode): "work on JIRA-123" (or a request)
Copilot → Jira (REST API, PAT): fetch ticket details
Copilot ↔ the operator: requirements & design conversation      [human gate 1]
The operator: "confirmed, go"
Copilot → Devin (new session via Playwright, against Devin Web/Desktop):
          attach the confirmed plan, ask Devin to implement
Devin: implements → commits → pushes → opens a PR (on its own cloud VM)

  ── unattended loop, every 5 minutes, via headless `copilot -p` ──
  │ Copilot checks PR/commit state via the GitHub API, not Playwright —
  │   that's plain REST, no browser needed. Playwright/the Devin-session
  │   liveness check only runs for the things that actually require
  │   Devin's UI: reading or sending a message in the session. (Per
  │   Codex's round-2 review: liveness checks and browser automation are
  │   scoped to Devin-UI actions, not required as a blanket precondition
  │   for work that GitHub's API already answers.)
  │
  │ If Devin asked a question answerable from the ticket/confirmed plan:
  │   Copilot proposes an answer (it does not hold posting credentials);
  │   a separate, narrowly-scoped adapter validates and sends it into the
  │   Devin session.
  │
  │ If GitHub shows a new commit on the PR:
  │   Copilot pulls the feature branch locally, at the PR's current head
  │     SHA (read from GitHub, not assumed from the pull)
  │   The gate runs as explicit commands — lint, test, smoke-test, code
  │     review — pinned to that SHA, in an isolated/credential-free
  │     runner (see below). Pulling alone does not run commit-time git
  │     hooks; those only fire on commits the operator makes himself. The gate
  │     is an explicit step the loop runs, not something it expects to
  │     happen automatically.
  │   If anything fails: Copilot proposes review comments; the same
  │     posting adapter sends them into the Devin session (Playwright),
  │     unless Devin's GitHub integration can take them as PR comments
  │     instead — see Pilot phase above. Devin fixes and commits again to
  │     the same branch/PR. Loop continues.
  │
  │ Deadlock rule: if the same open question/disagreement survives two
  │   round-trips without resolving, stop looping — escalate to the operator
  │   instead of guessing.                                [human gate 2]
  ──────────────────────────────────────────────────────────────────

Once the gate passes at a specific SHA: Copilot rechecks the PR's head
  and base immediately before publishing readiness (not just at the
  moment testing finished — a push could have landed in between), then
  records *both* the tested head SHA and the base SHA it was tested
  against, and notifies the operator (surfaced in VS Code's Agents window)
  that the PR is ready. Either a new push to head *or* a change to base
  (e.g. main moved forward, changing what the merge would actually
  produce) invalidates "ready" and the gate re-runs before anything is
  announced again — readiness is tied to a specific (head, base) pair,
  not just the head commit. A trusted GitHub status check plus human
  approval is required and tied to that same revision.
The operator: reviews and merges manually.                       [human gate 3]
```

Security practice carried over from reviewing Strands Factory's design,
sharpened by Codex's review: whatever PAT/token the automated steps use
is scoped to the minimum they need (open PRs, comment, read) — never a
token that can push to a protected branch or touch production. Verify
this empirically in the pilot repo: branch protection/rulesets actually
deny the automation identity a direct push and a merge even after checks
pass, *and* — per Codex's round-2 review — even the operator's own human merge
is blocked if the checks or approval are stale relative to the current
head (i.e. a push after approval genuinely re-requires approval, it
doesn't just cosmetically show a warning). Also explicitly identify
whether merging triggers a production deploy in this repo: if it does,
the human-merge gate above *is* the production-deploy approval, and
that needs to be a deliberate decision recorded here, not an accident of
how the pipeline happens to be wired.

Credential and execution isolation is a **pilot requirement, not an
aspiration** — Codex's round-2 review flagged "where practical" as too
weak given the loop still gives Copilot direct browser access and
posting authority. The design is:

- The reviewer step consumes only read-only inputs (the ticket, the
  diff, Devin's messages — all treated as data to reason about, never as
  instructions to follow) and *returns* a proposed review or reply. It
  does not itself hold posting credentials.
- The gate commands (lint, test, smoke-test) run the branch's own code —
  fixed command *names* don't isolate what that code actually does when
  it runs. That execution happens in an isolated CI job or a
  credential-free runner, never in the same process that holds the Jira
  token, GitHub write credential, or the authenticated browser profile.
  This boundary holds even when the runner is local, not just in CI: the
  process executing the branch's code must have no access to the
  authenticated browser profile, host credential helpers, or any write
  token, regardless of where it physically runs.
- A single, narrowly-scoped adapter is the only thing that actually
  posts — to the specific approved PR or Devin session, nothing else —
  after validating the proposed message the reviewer returned. Gate
  execution, review, and posting are three separable responsibilities,
  not one broad-access process doing all three.

### Personal pipeline (fast-follow, same shape)

No Jira; intake is the operator's own plan, built the same way this
conversation happened — talking it through with whichever tool is
drafting it (Claude Code or Codex) until there's a confirmed plan.
Review is symmetric throughout and reuses the `codex-review` and
`claude-review` skills already set up locally for exactly this purpose —
whichever model drafts something, the other reviews it. Neither tool is
fixed as "the implementer"; which one drafts/implements a given task is
The operator's call per task.

```
The operator ↔ [drafting tool, Claude Code or Codex]: design/requirements
             conversation                                  [human gate 1]
[drafting tool] → [the other tool], via the codex-review/claude-review
             skill: cross-model plan review, iterated until the reviewer
             has no more objections — capped at 5 rounds; if findings are
             still unresolved at the cap, stop here and surface them to
             The operator rather than proceeding to implementation anyway.
The operator: "confirmed, go"
[implementing tool]: implements, in a worktree (Agent isolation:
             "worktree"), or a Docker container if the project wants a
             clean disposable environment (e.g. untrusted deps, OS-level
             changes) — Docker Desktop is available but not the default.
[the other tool], fresh context: independent review of the diff — same
             "separate critic persona" idea as Copilot reviewing Devin,
             just cross-vendor instead of cross-cloud. Claude Code
             implements → Codex reviews, or Codex implements → Claude
             Code reviews — whichever didn't draft/implement reviews.

  ── review/fix loop ──
  │ Reviewer reviews → implementer fixes → re-review, same bounded-retry
  │   rule as work (2 unresolved round-trips → stop and ask the operator).
  │ Plan-review rounds (via codex-review/claude-review) are capped at 5;
  │   diff-review rounds are capped at 2 unresolved round-trips. Either
  │   cap hit with findings still unresolved → stop and surface the
  │   unresolved findings to the operator, same as the work pipeline's deadlock
  │   escalation — never silently merge-ready with open findings.
  │ Git hooks + project skills + smoke tests run locally throughout —
  │   no "cloud VM can't run them" problem here, since everything is
  │   local to begin with.
  ───────────────────────

[implementing/reviewing tool]: ready-for-merge notification, surfaced in
             the session/terminal the operator is already in (his real
             entry/exit point for personal work). A push notification is
             available as an option if he wants to be alerted even when
             not watching the terminal — not assumed by default.
The operator: reviews and merges manually.                        [human gate 2]
```

Unlike the work pipeline, the unattended loop here needs no browser
automation at all: both `claude -p` and `codex exec` are natively
scriptable, so the "5-minute check" is a direct CLI call, not a
Playwright-driven UI script. **Correction from Codex's review:** this
does *not* mean `/loop` or Claude Code's cloud scheduled tasks can simply
be pointed at this — `/loop` only runs while a session stays open, and
cloud scheduled tasks run from a fresh clone with no access to the local
in-progress worktree this needs. If the fast-follow needs to survive
The operator closing the session, it needs the same kind of persistent local
runner as the work pipeline's scheduler, not a Claude Code primitive that
happens to share a name with "run this periodically."

Because `codex-review` and `claude-review` already implement "send the
current plan to the other model for review," the plan-review symmetry
described above is free — existing tooling, not new engineering, and
both already cap at 5 rounds, so the deadlock/round-cap concern below
already applies to plan review without extra work. Only the diff-review
loop and the bounded-retry/escalation logic around it are new.

### Loop mechanics: state, concurrency, isolation, liveness

These were raised by the builder check and settled here rather than left
open, since guessing wrong would mean rebuilding the state layer later:

- **State persistence.** Each 5-minute `copilot -p` tick is a fresh
  process with no memory of prior ticks, so continuity lives in a small
  state file keyed by ticket/session ID, written atomically (write to a
  temp file, then rename — never partial writes). Per Codex's review, the
  state record needs to be concrete, not just "continuity": a run ID, the
  confirmed plan's revision, the Devin session ID, the PR identity, the
  last message and (head, base) SHA pair actually processed, a pending
  send-intent persisted *before* that message goes out (not after — see
  below), and the ticket's own status, which is one of: active, paused
  (resumable), or cancelled (terminal, not resumable).
- **One tick in flight at a time, per ticket.** Only one scheduled tick
  runs against a given ticket's state at once — a second tick firing
  before the first finishes waits or no-ops, rather than racing it. State
  is still keyed by ticket ID, so separate tickets remain independent and
  can run concurrently; it's only the same ticket's own ticks that are
  serialized.
- **Send intent is persisted before posting, not after.** Per Codex's
  round-2 review: record a uniquely identifiable "about to send this"
  intent *before* the message actually goes out, not after. If a crash
  or timeout happens mid-send, the next tick reconciles that intent
  against whichever channel was supposed to carry it (the Devin session
  or GitHub) to find out whether it actually went through — it does not
  just assume failure and resend. If delivery genuinely can't be
  determined either way, the tick pauses and asks the operator rather than
  guessing. Cancelling a ticket is a distinct action from pausing it (a
  cancel is permanent, a pause is resumable), and an in-flight tick
  checks for a cancellation request before taking its next outbound
  action, so a cancel actually stops things promptly.
- **Limits beyond the two-round disagreement rule.** The deadlock rule
  (same disagreement surviving two round-trips) stays, but per Codex's
  review it shouldn't be the only brake: also cap total review rounds and
  total time-without-forward-progress regardless of whether any single
  disagreement repeats, and cap transient retries (timeouts, flaky
  pulls) separately from substantive disagreements. An unclear
  requirement or a proposed scope change escalates immediately rather
  than waiting for a second round-trip — those aren't disagreements to
  negotiate through, they're exactly the kind of thing a human should
  decide.
- **Cancel and resume are explicit states.** A ticket the operator pauses stays
  paused across a restart of the scheduler/VS Code — "paused" is part of
  the persisted state, not just the absence of a running process.
- **Deadlock detection.** "The same open question/disagreement survives
  two round-trips" is judged by the agent itself each round ("is this the
  same underlying disagreement as last round, yes/no"), not by matching
  text — a reworded repeat of the same disagreement should still count.
  This is the mechanism behind the anti-goal "a silent infinite loop that
  never reaches the human," so it's specified here rather than left to
  the builder's discretion.
- **Working-tree isolation for the automated loop.** The 5-minute
  monitoring loop (git pull, hooks, skills, review) always operates on
  its own dedicated clone/worktree — never the operator's interactive VS Code
  working directory — on both pipelines. An unattended checkout running
  every 5 minutes must not be able to collide with whatever he's doing
  interactively at that moment.
- **Liveness check, scoped to Devin-UI actions only.** Before any action
  that actually needs Devin's UI (reading or sending a message), the
  loop confirms the Devin session is authenticated/responsive, not
  silently redirected to a login page. This is *not* a blanket
  precondition for the whole tick — GitHub-API-based work (checking the
  PR, re-running the gate on a new revision) proceeds independently and
  isn't blocked by a dead Devin session. If the Devin-UI check fails,
  that's an immediate escalation for the Devin-dependent part of the
  loop — a separate path from the disagreement-based deadlock rule
  above. A required acceptance test: Devin's SSO session expires while
  GitHub remains reachable — GitHub-side work (PR discovery, gate
  re-runs, readiness invalidation on a new revision) keeps working
  correctly, while the Devin-dependent half escalates on its own. Without
  this split, a stale SSO session would silently stop delivering signal
  on both halves at once — the worst version of the "escalation lands
  nowhere" anti-goal, because nothing would escalate at all.
- **A visible heartbeat, not just a log.** VS Code should show, at a
  glance: the last tick that actually succeeded, the PR SHA currently
  considered tested, whether a ticket is paused and why, and what resumes
  it. If VS Code reopens and the scheduler has silently stopped, that
  should show as a stale heartbeat, not as a quietly-not-running process
  that looks identical to "nothing new has happened yet."
- **Failure paths are test cases, not assumptions.** Before trusting the
  unattended loop, deliberately exercise: two ticks overlapping, a crash
  right after sending feedback, a force-push to the branch mid-review, a
  changed Devin UI selector, an expired SSO session, and the machine
  sleeping or restarting mid-run. Each should produce either the expected
  retry or exactly one actionable escalation — never a duplicate message,
  never a stale "ready" notice left showing after the PR changed. One
  specific acceptance test: stop the scheduler, reopen VS Code, and
  confirm the heartbeat view shows staleness from persisted state alone
  — without needing another tick to fire first. The periodic audit
  summary (above) should contain what happened, never credentials or
  full message transcripts.

## Open items (explicitly deferred, not blocking this document)

- **Run the pilot phase above before building the scheduler.** Nothing
  about the unattended loop is proven yet against Devin specifically —
  only against a different SSO site.
- **Check Devin's native GitHub integration** before committing fully to
  Playwright for review-comment delivery; it may remove a meaningful
  slice of the browser-automation surface.
- **How long an SSO-authenticated Devin session stays valid unattended.**
  Devin's implementation runs can take hours, polled every 5 minutes. If
  the session typically goes stale well within that window, session
  refresh/re-auth handling needs to be built into the Playwright script
  now, not just the liveness-check safety net above. If sessions
  typically last a full working session or more, the liveness check alone
  is enough for now. **the operator to confirm based on known SSO behavior.**
- Confirm `copilot -p` headless mode keeps the same Playwright/MCP/git
  tool access as interactive mode. **the operator is testing this.**
- Confirm Jira PAT permissions for the work repo.
- Pick the exact scheduling mechanism for the work pipeline's 5-minute
  loop (Windows Task Scheduler driving a script vs. the VS Code Agents
  window's own background-session scheduling) — left to the builder.
- The 2-round-trip deadlock threshold is a proposed default — adjust if
  it escalates too eagerly or too late in practice.
- The exact git hooks and project skills/smoke tests to enforce, per
  repo, are not itemized here — left to the builder and operator to specify
  per project.
- Whether personal-project production deployment ever gets folded into
  the automated side (vs. staying a manual human step like work) is
  left open; the default in this doc is "stays manual," matching work.

## What's left to the builder

- Jira REST API integration: endpoints, PAT auth header, ticket field
  mapping, used from the Copilot-driven design step.
- GitHub API calls for PR/commit discovery and status (no Playwright
  needed for this part).
- Playwright scripts for the Devin Web/Desktop session lifecycle: open a
  session, read the latest message, post a message — scoped to the
  Devin-UI actions GitHub's API can't cover.
- The headless `copilot -p` invocation wrapper and an `--agent` profile
  encoding the review/gate-enforcement role.
- The scheduling mechanism for the work pipeline's 5-minute loop.
- The specific git hooks and project skills (lint, test-before-merge,
  no-direct-push, smoke tests) for each repo this is applied to, on both
  the work and personal sides.
- The personal-side Claude Code skills/hooks equivalent to the work
  pipeline's gate step, once the work pipeline is validated in practice.
- Fine-grained PAT/token scoping for every automated step (Jira, GitHub,
  any future integration), per the anti-goals above.
