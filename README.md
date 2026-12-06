# AI Software Factory

Start here to run a personal project from a plan file or prepare a GitHub Enterprise pilot with Copilot and Devin.

| Environment | What works today | What remains |
| --- | --- | --- |
| Personal · Codex and Claude Code | Eighteen shared skills, a cross-platform installer, and an on-demand plan review command. One gateway change went from plan through isolated tests and independent diff review in a local session. | Implementation, gates, and diff review still require a coordinating session. Persistent scheduling and restart recovery are pending. |
| Work · GitHub Copilot and Devin | The design, pilot acceptance criteria, copy/paste setup prompts, and real (unpiloted) scaffolding are available: a Jira reader, a read-only GitHub client plus a separate single-purpose poster, a Devin-liaison skill for Playwright-driven session interaction, a scheduled tick script with GitHub-first cheap checks and the two-round deadlock cap enforced in code, and a scheduler registration script. | None of the scaffolding has been run against a real work repo, Jira, or Devin session — the pilot in [the setup guide](docs/work-setup.md) is still what proves or disproves it. |

**At work:** open the [Copilot and Devin setup guide](docs/work-setup.md). Start with the Copilot prompt. It works with read-only repository access and asks Copilot to identify the checks already used in the selected project. The Devin prompt is for the next stage.

**For the full architecture:** read the [personal and work design](docs/superpowers/specs/2026-12-05-ai-software-factory-design.md). Its implementation order is work-first for the unattended factory. The personal gateway experiment validated an on-demand subset independently.

**On macOS:** the personal pipeline and shared skill-sync mechanism run the same way via `pwsh` (PowerShell 7+, `brew install powershell`) — see the [Mac setup guide](docs/mac-setup.md). The work pipeline is Windows-only. It requires organization-approved integrations.

## Technology baseline

Verified on 2026-12-06. For new projects select the latest compatible general-availability release from the linked channel. For existing projects start from their manifest, lockfile, runtime and framework BOM. A new GA release alone does not authorize a migration.

| Stack | Factory baseline |
| --- | --- |
| Frontend | React and React DOM 19.3.1, TypeScript 7.0.2. Check the npm stable tags for [React](https://registry.npmjs.org/react/latest), [React DOM](https://registry.npmjs.org/react-dom/latest), and [TypeScript](https://registry.npmjs.org/typescript/latest). |
| Python | Use the latest supported patch for the project's declared Python 3.13, 3.14, or 3.15 minor. Test each minor the package claims to support. [CPython release status](https://devguide.python.org/versions/) |
| Java | Target Java 25 for new factory examples. Select Spring Boot 4.2.0 GA or Quarkus 4.0.1 GA according to the project. Quarkus 3.40.2 is the maintained LTS alternative. [JDK 25](https://openjdk.org/projects/jdk/25/) · [Spring Boot](https://spring.io/projects/spring-boot/) · [Quarkus releases](https://quarkus.io/releases/) |
| Platform | Docker, GitHub Actions, Kubernetes 1.37 (match the cluster), Helm 4, OpenShift (4.x behavior; confirm details on 5.0). |
| Node.js | Node.js 26 LTS. NestJS 12 for backend examples (ESM-only core, Vitest by default). [NestJS migration guide](https://docs.nestjs.com/migration-guide) |
| Data and services | PostgreSQL 19 (newest GA), Oracle 19c/23ai, Db2 for LUW 12.1 and z/OS, SQLite 3.54, MongoDB 9.0, Redis 8 or Valkey 9, DuckDB. Match each production version. MinIO Community Edition is archived, so new projects pick a maintained S3-compatible store. |
| Security references | OWASP Top 10:2025, API Security Top 10:2023, LLM Top 10:2026, Agentic Applications Top 10:2026, ASVS 5.0.0, CWE Top 25 (2025), CVSS 4.0, NIST SP 800-63B-4. |

Generic debugging, testing, review and build skills follow the target project's toolchain. For COBOL, use the dialect, source format, copybooks and test environment declared by that repository. A host-only test remains pending until it runs on the approved host or CI runner. Frontend guidance covers Ant Design directly and through Refine. Skills with several stacks keep stack-neutral rules in `references/agent.md` and load one file per stack (for example `api-designer/references/nestjs.md` or `database-specialist/references/oracle.md`).

## Start a personal project

On Windows, use PowerShell 7.3 or later, a stable checkout of this repository, and authenticated Codex and Claude Code CLIs. Run these commands from the factory root:

```powershell
pwsh -File scripts/sync-user-skills.ps1
pwsh -File scripts/sync-user-skills.ps1 -Check
pwsh -File scripts/review-local-plan.ps1 -Plan docs/plans/gateway-smoke-coverage.md
```

The first command links the [shared skills](skills) into the user discovery directories. Allow those links to keep pointing at this checkout. For your own task, substitute a Markdown plan containing the target repo, base revision, requested outcome, evidence, and acceptance checks. A Jira account is optional. The review command sends the supplied plan to Claude.

The command runs one review round. Exit 0 means approved, 2 means revise, and 1 means incomplete or failed. Revise the file and use `-PreviousFindings` for the next round. Medium effort is the default; use `-Effort high` for complex plans. The review skills cap plan review at five rounds.

After you confirm the reviewed plan, the implementing agent works in a dedicated worktree, runs project checks, and requests a fresh diff review from the opposite model. Record the base, head, test evidence, and verdict. You decide when to merge.

Use the `plan-author` skill to write that plan. It records the base revision, the evidence at that revision, and acceptance checks that pass or fail, because the plan reviewer runs without repository access.

## Security reviews and findings

| Stage | Skill | Output |
|---|---|---|
| Plan adds or changes a trust boundary | `threat-model` | STRIDE threats per data flow, mapped to OWASP IDs, with acceptance checks added to the plan |
| Diff touches auth, tenant data, outbound requests, dependencies, CI, or LLM tools | `security-auditor` | Findings with CWE, OWASP IDs, a CVSS 4.0 vector, evidence, fix, and regression test |
| Scanner output, pentest report, or incoming bug bounty report | `security-findings-triage` | A status per finding, an opposite-model check before closing High findings as not exploitable, and a release verdict |
| Bounty submission or security advisory | `security-findings-triage` (report section) | A draft separating demonstrated impact from potential impact, for a human to review and send |

The three review stages end with one `VERDICT:` line, like the plan and diff reviews. Report drafts carry no verdict: a human reviews and sends them. A High or Critical finding closed as not exploitable stays release-blocking until the opposite model agrees or the operator records a risk acceptance. Reports and scanner output are treated as untrusted data. Text that tries to steer the reviewer, set the verdict, or skip verification is flagged as a manipulation attempt; ordinary reproduction or verification steps are just evidence. Testing third-party targets for a bug bounty is out of the factory's scope: requests to run scanners against external hosts may be blocked by model safeguards, and scope decisions stay with the researcher.

## Before committing or pushing factory changes

Install Gitleaks 8.30.1 or later and enable the included hooks in each clone with `git config --local core.hooksPath .githooks`. If your clone already uses custom hooks, integrate these checks with them first. The commit hook scans staged changes. The push hook scans the history reachable from each outgoing branch or tag. A missing scanner or a finding stops the operation. Contributors can bypass local hooks, so use a required CI check if the repository needs server-side enforcement.

Review changed skill examples for unsafe defaults and authorization errors as well. Secret scanning alone cannot detect those design flaws.

### Gateway pilot result

The [gateway pilot plan](docs/plans/gateway-smoke-coverage.md) corrected a single documentation claim in a dedicated worktree. Ruff passed, pytest reported 318 passed with one deprecation warning, the catalog registered 22 tools, and all three smoke routes returned HTTP 200. Claude approved the revised plan and final diff. Three tests initially failed because the isolated runner lacked the sibling platform inventory. Mounting the platform service inventory read-only fixed all three on the same revision. This pilot exercised local handoff through review; enterprise access and unattended operation need their own pilot.
