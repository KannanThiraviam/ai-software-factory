---
name: plan-author
description: Use when writing or revising an implementation plan for the factory, such as a plan file for review-local-plan.ps1, a plan to hand to codex-review or claude-review, or a confirmed design that Devin or another implementer will build from a Jira ticket or request.
---

# Plan author

A factory plan is reviewed on its supplied evidence alone. The reviewer runs with no tools and can't open the repository. So the plan must carry the facts it relies on, pinned to a revision, plus acceptance checks that pass or fail.

## Gather before writing

When the target checkout is available, collect:
- **Base revision**: `git -C <target> rev-parse HEAD` and `git -C <target> status --short`.
- **Evidence**: for every claim the plan depends on (a file exists, a function behaves a certain way, a dependency is present, a gate command exists), the path and line at that revision, with a short excerpt. Read excerpts from the commit, `git -C <target> show <sha>:<path>`, not from the working tree, so the evidence matches the recorded SHA even when the tree is dirty.
- **Uncommitted changes the plan depends on**: include them as a separate, labeled patch, so the tool-less reviewer can tell base facts from working-tree changes. `git -C <target> diff <sha>` covers both staged and unstaged edits to tracked files. Untracked files (`??` in `git status --short`) appear in no diff, so attach the contents of each relevant one. Otherwise state that the plan ignores them.
- **Gates**: the project's actual lint, test, and smoke commands, taken from its CI config, build files, or README. Don't use generic commands.

When the checkout isn't available, write `UNVERIFIED` against each claim and put "record base revision and verify evidence" as the first acceptance check. A plan with unverified claims gets `VERDICT: REVISE` from the reviewer by design.

## Plan file shape

Write the plan as Markdown in this order. Every section is required. Write "none" only after checking.

~~~markdown
# <Outcome in a few words>

- Target repo: <name and path or URL>
- Base revision: <full SHA> (<clean | dirty: files; plan depends on them: yes, patch attached | no>)
- Requested by: <ticket ID or "operator request">

## Requested outcome
<What will be true afterwards, in one or two sentences. Behavior, not tasks.>

## Evidence at base
- <claim> — `<path:line>`: `<excerpt>`
- ...

## Change
1. <step, naming files>
2. ...

## Out of scope
- ...

## Risks and decisions
- <risk or open decision> → <how the plan handles it, or "operator decides">

## Security
<"No trust boundary changes", or a link to and summary of the threat-model output with its acceptance checks.>

## Acceptance checks
- [ ] <observable check: command + expected result, or request + expected response>
- [ ] Project gates pass at the reviewed head: <exact commands>
- [ ] Independent diff review by the opposite model reports VERDICT: APPROVED on the final head
~~~

## Acceptance checks that work

| Weak | Strong |
|---|---|
| "Rate limiting works" | "The 6th failed login for the same account within 15 min returns 429 with `Retry-After`" |
| "Tests pass" | "`uv run pytest tests/auth` passes; the new test fails at base" |
| "Handle Redis outage" | "With Redis stopped, login returns 503 (fail closed) and logs `rate_limit_backend_unavailable`" |

## Hand-off

- A plan that adds or changes a trust boundary gets a **threat-model** pass first. Its acceptance checks go into this plan.
- Then run `pwsh -File scripts/review-local-plan.ps1 -Plan <file>`, or the opposite-model review skill. Revise until the verdict is `APPROVED`, capped at five rounds.
- Implementation waits for the operator's explicit confirmation of the reviewed plan.
