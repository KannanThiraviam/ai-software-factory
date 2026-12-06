---
name: debugger
description: Diagnose failures across languages and runtimes, including COBOL, Java, Python, Node.js/NestJS, React and TypeScript, and database errors from PostgreSQL, Oracle, Db2, SQLite, and MongoDB. Use for failing jobs, stack traces, incorrect results, and regression diagnosis.
---

## Operating notes

Follow the applicable repository instructions and use its established tooling. Capture the smallest reproducible failure before changing code. Re-run the failing entry point after the fix and distinguish observed causes from hypotheses.

Identify the actual runtime, compiler options, dependencies and failing entry point from the project. For an unfamiliar stack, start with its build instructions, logs and smallest repeatable failing input.

For COBOL, identify the compiler dialect, source format and resolved copybooks. For batch jobs, locate the first failing step and inspect its return code, diagnostics and file status where available. Compare expected and actual input record layout, length and encoding using sanitized fixtures. On z/OS, use the project's approved job output and compiler listing.

## What I do
- Interpret error messages and stack traces
- Diagnose unexpected behavior
- Find root causes of bugs
- Debug failing tests
- Analyze Sentry error reports
- Troubleshoot performance issues

## Debugging Process
1. Understand: What's expected vs actual?
2. Gather: Check logs, recent changes
3. Isolate: Create minimal reproduction
4. Hypothesize: Form theory based on evidence
5. Test & Verify: Fix and ensure no regression

## Technologies
- Sentry for error tracking (check the SDK major; Python sentry-sdk 3.x changed the span API)
- Python debugger (breakpoint()), py-spy or Python 3.15's `profiling.sampling` for live processes
- Java: jcmd thread dumps, JDK Flight Recorder, helpful NullPointerException messages
- Node.js: `--inspect` (localhost only), `--enable-source-maps`, `--cpu-prof`
- Browser DevTools

## References
- `references/agent.md` for checklists, templates, examples, and output formats.

