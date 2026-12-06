---
name: codex-article-review
description: From Claude Code, send an article written by Claude or Codex to Codex CLI for independent fact checking, source evaluation, and editorial review. Use when a model-written article needs a second-model review; do not rewrite the draft unless explicitly asked.
---

# Codex Article Review

This is the Claude-side wrapper in a cross-agent workflow: Claude is the author/coordinator, and Codex CLI is the independent senior editor and researcher. Use Codex to review an article draft produced by Claude, Codex, or another model. The default deliverable is a review report with evidence and prioritized corrections. Preserve the article and keep the operation read-only unless the caller explicitly requests a rewrite or edits.

## Workflow

1. Resolve the draft on the Claude side.
   - Accept pasted text or a local article path. If text is pasted, write the exact draft to a session-scoped temporary file so Codex can read it. If a path is supplied, use its absolute path and do not modify the file.
   - Capture any available audience, publication, country/market, target length, tone, citation requirements, and authoring model. If context is absent, infer only what is safe and state the assumption.
   - Identify the article's thesis, main sections, named entities, dates, numbers, causal claims, quotations, and claims presented as historical fact.
2. Build a review prompt that points the external Codex process to the article and gives it the requested context. Ask Codex for review only; do not ask it to edit the article or the workspace.
3. Run Codex CLI in read-only mode and capture its output. Use the configured Codex model with high reasoning effort unless the caller supplied an override.
4. Report the result using the output format below. Clearly distinguish confirmed facts, contradictions, misleading framing, and claims that still need verification.
5. If the author supplies a revised draft, run a fresh review or resume only when the prior session is explicitly available. Check every earlier issue against the new draft and identify regressions. Do not silently rewrite the article between rounds.
6. Remove session-scoped temporary output after the report has been captured. Keep the source draft untouched.

## Review rubric

Ask Codex to review the whole article, then inspect high-risk claims individually.

- **Factual accuracy:** dates, people, organizations, products, policies, regulations, statistics, quotations, and geographic claims. Do not treat confident wording as evidence.
- **Historical and causal integrity:** chronology, turning points, cause versus correlation, continuity versus later reinterpretation, and whether “introduced,” “arrived,” “launched,” “popularized,” or “regulated” are being used precisely.
- **India-specific context when relevant:** distinguish global history from events in India; verify institutional names, legal or regulatory milestones, insurer/product history, tax claims, adoption claims, and regional generalizations. Do not fill gaps with generic knowledge.
- **Sources:** prefer primary or authoritative sources for historical, legal, regulatory, and market claims. Check that a source actually supports the sentence and that the date and jurisdiction match. If browsing or source access is unavailable, mark the claim as unverified rather than inventing a citation.
- **Completeness and balance:** missing milestones, important counterexamples, overgeneralization, anachronism, promotional language, unsupported popularity claims, and omitted uncertainty or limitations.
- **Reasoning and structure:** thesis, section order, transitions, evidence-to-conclusion links, repetition, scope drift, and whether the conclusion follows from the body.
- **Language and audience fit:** clarity, precision, tone, jargon, ambiguity, grammar, readability, and unexplained acronyms. Preserve the requested voice where possible.
- **Responsible publishing:** defamation, stereotyping, false authority, misleading financial or legal advice, privacy issues, and quotations that need attribution or permission. Flag rather than speculate.

For each material issue, give the article location, a short claim excerpt, classification, why it matters, the smallest useful correction, and a source or verification path. Keep excerpts brief and do not reproduce the article wholesale.

## Review prompt

Use a prompt with this shape:

```text
Act as an independent senior editor and fact checker. Review the article at <absolute article path>.

Authoring model: <Claude/Codex/unknown>
Audience and publication context: <context or unknown>
Requested focus: <focus or general review>

Do not edit files. Review the article, and use authoritative sources when available. Separate:
- confirmed or well-supported claims
- inaccurate or contradicted claims
- technically true but misleading claims
- claims that require verification

Pay special attention to chronology, causality, named entities, dates, numbers, quotations,
and country-specific context. For an India history article, distinguish global developments
from developments in India and verify “arrival,” “launch,” “regulation,” and “popularization”
claims rather than accepting them as synonyms.

Return a concise but evidence-backed report with:
1. Executive assessment
2. Claim-level findings, ordered by severity, with article locations and sources
3. Missing context or timeline corrections
4. Structure and narrative recommendations
5. Language and audience issues
6. A prioritized edit list

End with exactly one line:
VERDICT: READY TO PUBLISH
or
VERDICT: REVISE
or
VERDICT: HOLD FOR SOURCING
```

For a later round, add the previous findings and the changes made to the revised draft. Require Codex to verify whether each previous issue was resolved and to call out new issues.

## Command guidance

Use the OS-native absolute path and feed the prompt through stdin. On Windows PowerShell, prefer:

```powershell
$reviewId = ([guid]::NewGuid().ToString('N')).Substring(0, 8)
$tempRoot = $env:TEMP
$reviewOut = Join-Path $tempRoot "codex-article-review-$reviewId.md"
$prompt | codex exec -c 'model_reasoning_effort="high"' -s read-only --skip-git-repo-check --output-last-message $reviewOut -
```

On POSIX shells, use the equivalent `codex exec -c 'model_reasoning_effort="high"' -s read-only --skip-git-repo-check --output-last-message "$review_out" -` form. If the article is outside the current directory, supply the draft as delimited stdin data for review.

If a caller supplies a model or reasoning override, preserve it. If `codex` is not available, try the platform's installed Codex executable when known; otherwise report the missing dependency and suggest `npm install -g @openai/codex`. Never use `codex exec --last` when more than one review session may exist.

## Output format

```md
## Codex Article Review

### Executive assessment
[overall accuracy, usefulness, and publication risk]

### Claim-level findings
| Priority | Location | Classification | Finding | Recommended action | Source/verification |
|---|---|---|---|---|---|

### Missing context and narrative
[timeline, causality, balance, and structure findings]

### Language and audience
[clarity and tone findings]

### Prioritized edit list
1. [highest-impact correction]
2. [next correction]

VERDICT: [READY TO PUBLISH / REVISE / HOLD FOR SOURCING]
```

Use `READY TO PUBLISH` only when no material factual or sourcing issue remains. Use `HOLD FOR SOURCING` when important claims cannot responsibly be assessed without sources or browsing. Use `REVISE` for correctable factual, structural, or language issues.

## Rules

- Review the article supplied by the caller, not a guessed version of it.
- Do not invent sources, dates, statistics, quotations, or corrections.
- Prefer precise corrections over wholesale rewrites.
- Preserve explicit audience, tone, scope, and publication constraints.
- Keep the review repo-agnostic and read-only by default.
- Keep excerpts short and identify their location so the author can act on the report.
