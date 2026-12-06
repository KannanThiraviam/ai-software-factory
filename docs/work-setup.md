# Set up a work pilot with GitHub Copilot and Devin

Use this guide in your approved work environment. Start with one GitHub Enterprise repository you can read. Your read access is enough to inspect source, workflows, and visible PR evidence. Copilot's access, Devin's repository installation, Jira access, permission to post checks, and the ability to open a PR each need independent verification.

## 1. Paste into GitHub Copilot in VS Code

Open the selected work repository. Replace the placeholders, then paste this block. If Copilot can read the factory checkout, also attach the [full factory design](superpowers/specs/2026-12-05-ai-software-factory-design.md). Otherwise the prompt can stand alone.

```text
Prepare a read-only setup assessment for a one-ticket engineering pilot.
Target GitHub Enterprise repository: <enterprise host / owner / repo>
Pilot input: <approved Jira key, or paste a small approved request for discovery>
My GitHub Enterprise repository access is read-only. Use the existing approved work identity.

1. Read repository instructions, contribution docs, existing CI workflows and test commands. Identify the default branch, how PRs are reviewed, which checks protect merge, and whether merge triggers deployment. Cite paths. Label settings you cannot inspect as unknown.
2. Draft a small plan with explicit acceptance criteria, exact local or CI gates, and an isolated execution environment. Separate observed evidence from permissions an owner must confirm.
3. Prepare an access table for my identity, Copilot, the Devin integration, the test runner, and the narrowly scoped feedback/status publisher. For each, state the operation, target, and evidence or missing approval. Keep tokens and private configuration out of the report.
4. Return the proposed plan, the smallest manual pilot, and any owner requests in this session. Keep repository, Jira, and Devin operations read-only during discovery. Wait for me to confirm the plan before handing it to Devin.
```

If no ticket or Jira credentials are available, use an approved written request to rehearse discovery. Record Jira intake as unverified. A read-only pilot can also replay an existing PR and produce a local gate report. Opening a new PR or publishing a trusted check requires an authorized work identity for that operation.

## 2. Paste into Devin after plan confirmation

Use the organization's approved Devin workspace. Copy the **confirmed plan and checks** from Copilot into this block. The work repository owner or integration administrator must confirm Devin's access to the one target repo and feature-branch PR workflow before implementation.

```text
Implement this confirmed pilot task in <enterprise host / owner / repo>.
Ticket or request: <identifier>
Target base branch and revision: <branch and SHA>
Confirmed plan, acceptance criteria, and commands: <paste them here>

First verify that your work integration can read this repository and open a feature-branch PR. If access is missing, report the missing permission and stop. Use a dedicated branch. Keep the change within the plan, run the available checks, and report any checks that require the isolated work runner. Return the PR identifier, base and head SHAs, changed files, and test evidence. Surface scope questions to me. Leave protected branches, merge, and deployment to the authorized human workflow.
```

## 3. Prove the work pipeline before scheduling it

1. **Exercise real intake and delivery.** Verify the permitted Jira read method, open and resume the actual Devin session, and exchange one approved reply. Check whether Devin consumes PR review comments before building browser-based delivery. Use the GitHub Enterprise host for PR operations.
2. **Verify the proposed merge.** In a credential-free runner, test the merge result for the recorded base and head. Give Copilot read-only evidence for review. A separate narrowly scoped adapter publishes approved feedback or status to the selected session or PR.
3. **Exercise the failure paths.** Move the base with the head unchanged and verify readiness expires. Check stale approvals and branch protection with the owner in an approved pilot repo. Trigger an escalation, expire the Devin SSO session, and restart VS Code. Confirm GitHub-side checks still work and the escalation reaches you.
4. **Prove noninteractive execution.** Repeat the pilot command with the actual planned Windows identity and working directory. Confirm the scoped headless Copilot tools and visible escalation work there. Record which evidence the read-only account can see and which tests need the owner.
5. **Then build the recurring runner.** The design calls for a five-minute check, one worker per ticket, durable pause/cancel state, duplicate-send recovery, a visible heartbeat, bounded retries, and readiness tied to the latest base/head pair. You perform the final merge.

Use the [design's pilot checklist and failure cases](superpowers/specs/2026-12-05-ai-software-factory-design.md) as acceptance criteria. The prompts prepare the pilot. Successful setup requires observed results in the work environment.

## 4. What's now built, and what still isn't

The scaffolding below exists in `scripts/work/` and `skills/devin-liaison/`.
None of it has been run against a real work repo, real Jira, or a real
Devin session — building it does not satisfy step 3's pilot. Treat it as
ready to exercise during the pilot, not as already proven.

- `factory-state.psm1` — per-ticket JSON state (run id, plan revision,
  Devin session, PR identity, last processed head/base SHA, a send-intent
  persisted *before* sending, round counters), atomic writes, a per-ticket
  tick lock, and a heartbeat.
- `jira-client.psm1` — read-only issue fetch. Supports both Cloud (Basic
  auth, email + API token) and Data Center (Bearer PAT) — **confirm which
  one applies before using this**, that's still an open item.
- `github-client.psm1` — read-only: PR head/base, combined commit status,
  branch protection (best-effort; needs admin:read to actually confirm it).
- `github-poster.psm1` — the *only* module that writes to GitHub (one PR
  comment function). Kept in its own file deliberately, separate from the
  read-only client, so the code that decides what to say and the code
  that's allowed to say it stay apart.
- `skills/devin-liaison/SKILL.md` — instructions (not hardcoded selectors,
  since nobody building this has seen Devin's actual DOM) for an agent with
  Playwright access to check session liveness, read Devin's latest
  message, and send an already-approved message. Enforces "propose, don't
  post" at the instruction level, since there's no API to enforce it with
  a credential.
- `copilot-tick.ps1` — one scheduled tick: cheap GitHub-only check first
  (no LLM call if nothing changed), an LLM call only when something needs
  judgment, and the two-round disagreement cap plus immediate
  scope-decision escalation enforced in the script itself, not left to the
  model to self-police. The `copilot -p` invocation flags are a best guess
  from public docs — confirm them against your own `copilot -p` tool-access
  check (design doc open item) before trusting this.
- `register-work-scheduler.ps1` — registers the Windows Scheduled Task
  that calls `copilot-tick.ps1` every 5 minutes. **Do not run this until
  step 3's pilot has actually passed** using this exact script, identity,
  and working directory — that's the whole point of the pilot phase.

### Open findings from the scaffold review

- The tick invokes the supplied gate script inside the process holding the posting token. Only a trusted operator-owned adapter that dispatches to a separate credential-free runner belongs at that path. Running branch-controlled commands directly there violates the isolation requirement.
- The tick and scheduler currently use the GitHub client's default public API base. GitHub Enterprise Server requires a configurable, validated enterprise API endpoint passed through every read and post. Resolve this before supplying a GHES credential.
- The gate callback receives the head SHA. The tick compares the base SHA after the run, but has no evidence that the gate tested that exact base/head merge result. Bind gate evidence to both SHAs before treating a pass as merge readiness.
