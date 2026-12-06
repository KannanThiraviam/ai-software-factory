---
name: threat-model
description: Use when a plan, design, or feature proposal adds or changes a trust boundary, such as new endpoints, file uploads, external integrations, webhooks, authentication or tenant changes, background workers, or LLM features with tools, retrieval, or memory. Use it before implementation and before the factory plan review.
---

# Threat model

Model the design while it is still a plan, so mitigations become acceptance criteria instead of review findings. The output feeds the plan file that `review-local-plan.ps1` or the opposite-model plan review checks.

## Procedure

1. **Elements.** List actors, processes, data stores, and external services from the plan. Mark which actors are untrusted. Also mark untrusted content, such as uploaded files, third-party documents, webhook bodies, and model output.
2. **Boundaries and flows.** Number each data flow that crosses a trust boundary (browser→API, API→object store, worker→LLM, LLM→tool, service→third party).
3. **Threats per flow.** Apply STRIDE to each numbered flow: Spoofing, Tampering, Repudiation, Information disclosure, Denial of service, Elevation of privilege. For LLM or agent flows, also check prompt injection through every untrusted input, tool misuse, excessive agency, and output rendering. Map each threat to its OWASP ID: A01–A10:2025, API1–API10:2023, LLM01–LLM10:2026, or ASI01–ASI10.
4. **Mitigate with a test.** Each mitigation needs an observable acceptance check that a test or reviewer can verify. Prefer removing a capability over guarding it, for example an LLM summarizer with no tools.
5. **Amend the plan.** Write the acceptance checks as plan additions, and list design questions only the operator can answer.

## Output contract

Every section is required. Write "none" when a section is empty after checking.

~~~markdown
## Threat model: <feature> (plan revision <rev or date>)

### Elements
- Untrusted actors/content: ...
- Trusted processes/stores: ...

### Trust-boundary flows
1. <from> → <to>: <data>
2. ...

### Threats
| ID | Flow | STRIDE | OWASP | Threat | Severity | Mitigation | Acceptance check |
|----|------|--------|-------|--------|----------|------------|------------------|
| T1 | 1 | E | A01:2025 / API1:2023 | Authenticated tenant B user reads tenant A's contract by ID | Critical | Query by ID and caller's tenant | "Request with tenant B token for tenant A object returns 404" |

### Plan amendments
- Add acceptance check: ...
- Remove/change design element: ...

### Questions for the operator
- ...

VERDICT: REVISE
~~~

The template shows `REVISE` as an example.

`REVISE` when any High or Critical threat has no mitigation in the plan yet. The amendments section is what turns this into `APPROVED` on the next round. End with exactly one `VERDICT:` line.

## Severity

Rate by consequence first, then lower one level when exploitation needs an uncommon precondition (a privileged account, a race, user interaction with a crafted artifact):
- **Critical**: code execution, cross-tenant data access, or takeover of any account, triggerable by any authenticated user or by unauthenticated input.
- **High**: cross-user access within a tenant, data exfiltration through a tool or channel, or privilege escalation.
- **Medium**: abuse, cost exhaustion, or denial of service that needs sustained effort. Also information disclosure of low-sensitivity data.
- **Low**: defense-in-depth gaps with no direct consequence.

Being reachable without authentication doesn't make a threat Critical by itself; the consequence decides.

## Common mistakes

- Listing generic threats ("SQL injection") with no flow attached. Every row names its numbered flow.
- Writing mitigations as intentions ("validate input") instead of checks that pass or fail.
- Treating model output as trusted because the prompt is ours. Its content follows whatever untrusted text it read.
- Skipping repudiation. Security-relevant actions need an audit record that the actor can't erase.
