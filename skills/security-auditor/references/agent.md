# Security auditor reference

Lists were verified against owasp.org, genai.owasp.org, cwe.mitre.org, first.org, and NIST on 2026-12-06. Before relying on a list for a new review, check its publisher for a newer edition.

## OWASP Top 10:2025

| ID | Category | Look for |
|----|----------|----------|
| A01:2025 | Broken Access Control (now includes SSRF) | Object lookups not scoped to the caller/tenant; missing role checks; CORS `*` with credentials; server fetching client-supplied URLs |
| A02:2025 | Security Misconfiguration | Debug on, default credentials, verbose errors, permissive CORS, missing headers, public buckets |
| A03:2025 | Software Supply Chain Failures | New or typosquatted packages, install scripts, unpinned CI actions, unverified images, missing lockfile |
| A04:2025 | Cryptographic Failures | Weak or home-made crypto, non-CSPRNG tokens, plaintext secrets, TLS verification disabled |
| A05:2025 | Injection (SQL, NoSQL, OS command, LDAP, template, XSS) | String-built queries, shell calls with input, template source from users, raw HTML rendering |
| A06:2025 | Insecure Design | Missing rate limits on business flows, trust in client-side checks, no abuse cases |
| A07:2025 | Authentication Failures | Weak password policy, no MFA on sensitive flows, session fixation, JWT `alg` confusion, long-lived tokens |
| A08:2025 | Software or Data Integrity Failures | Unsafe deserialization, unsigned updates, CI artifacts without provenance |
| A09:2025 | Security Logging and Alerting Failures | Security events not logged, secrets or PII in logs, no alert on repeated denials |
| A10:2025 | Mishandling of Exceptional Conditions | Fail-open on error, swallowed exceptions in auth paths, partial state after failure, stack traces to clients |

## OWASP API Security Top 10:2023 (current edition)

API1 Broken Object Level Authorization · API2 Broken Authentication · API3 Broken Object Property Level Authorization · API4 Unrestricted Resource Consumption · API5 Broken Function Level Authorization · API6 Unrestricted Access to Sensitive Business Flows · API7 Server Side Request Forgery · API8 Security Misconfiguration · API9 Improper Inventory Management · API10 Unsafe Consumption of APIs

## OWASP Top 10 for LLM Applications 2026

LLM01 Prompt Injection · LLM02 Sensitive Information Disclosure · LLM03 Excessive Agency · LLM04 Supply Chain · LLM05 Data and Model Poisoning · LLM06 Unbounded Consumption · LLM07 Misinformation · LLM08 Hidden Context Exposure · LLM09 Vector and Embedding Weaknesses · LLM10 Improper Output Handling

## OWASP Top 10 for Agentic Applications 2026 (December 2025)

ASI01 Agent Goal Hijack · ASI02 Tool Misuse and Exploitation · ASI03 Identity and Privilege Abuse · ASI04 Agentic Supply Chain Vulnerabilities · ASI05 Unexpected Code Execution · ASI06 Memory and Context Poisoning · ASI07 Insecure Inter-Agent Communication · ASI08 Cascading Failures · ASI09 Human-Agent Trust Exploitation · ASI10 Rogue Agents

LLM and agent review questions:
- Which inputs can an outsider influence (documents, emails, web pages, tickets, PR text, tool results)? Treat all of them as possible instructions to the model (LLM01, ASI01).
- Which tools can the model call, with whose credentials, and is any call irreversible or outward-facing without human approval (LLM03, ASI02, ASI03)?
- Is model output rendered as HTML, executed, or used in a query without validation (LLM10, ASI05)?
- Can retrieved content or memory written by one user influence another user's session (LLM09, ASI06)?
- Are token budgets, loop counts, and spend capped (LLM06, ASI08)?

## CWE IDs

The 2025 CWE Top 25 is built from 39,080 CVE records. Cross-site scripting (CWE-79) is #1, and Missing Authorization (CWE-862) rose to #4. The full ranked list is at https://cwe.mitre.org/top25/archive/2025/2025_cwe_top25.html. Use the precise CWE in each finding, not a category. The table below is a **selection** of IDs common in this factory's stacks, some inside and some outside the Top 25. It isn't the Top 25 itself.

| CWE | Name |
|-----|------|
| CWE-79 | Cross-site Scripting |
| CWE-89 | SQL Injection |
| CWE-22 | Path Traversal |
| CWE-78 | OS Command Injection |
| CWE-862 / CWE-863 | Missing / Incorrect Authorization |
| CWE-639 | Authorization Bypass Through User-Controlled Key (IDOR/BOLA) |
| CWE-915 | Mass Assignment |
| CWE-918 | Server-Side Request Forgery |
| CWE-502 | Deserialization of Untrusted Data |
| CWE-1336 | Template Injection |
| CWE-943 | NoSQL / Query Logic Injection |
| CWE-1321 | Prototype Pollution |
| CWE-352 | Cross-Site Request Forgery |
| CWE-1427 | Improper Neutralization of Input Used for LLM Prompting |

## CVSS 4.0

Vector: `CVSS:4.0/AV:[N|A|L|P]/AC:[L|H]/AT:[N|P]/PR:[N|L|H]/UI:[N|P|A]/VC:[H|L|N]/VI:[H|L|N]/VA:[H|L|N]/SC:[H|L|N]/SI:[H|L|N]/SA:[H|L|N]`

- `AT` (attack requirements) is new in 4.0. Use `P` when exploitation depends on conditions of the deployment the attacker doesn't control, such as winning a race or holding a man-in-the-middle position. For Base scoring, assume the vulnerable configuration is present: a configuration prerequisite alone doesn't make `AT:P`.
- `VC/VI/VA` measure impact on the vulnerable system. `SC/SI/SA` measure impact on subsequent systems (for example, an SSRF that reaches cloud metadata).
- Scores come from MacroVector lookup plus interpolation, not a closed formula a reviewer can do by hand. Compute them:

```python
from cvss import CVSS4          # pip install cvss
CVSS4("CVSS:4.0/AV:N/AC:L/AT:N/PR:L/UI:N/VC:H/VI:N/VA:N/SC:N/SI:N/SA:N").base_score
```

## Authentication rules: NIST SP 800-63B-4 (July 2025)

- Passwords used as the only factor: at least 15 characters. As one factor of MFA: at least 8. Accept at least 64 characters and all printable characters, including spaces and Unicode.
- No composition rules and no periodic forced rotation. Force a change only on evidence of compromise.
- Check new passwords against a breached or common-password blocklist.
- Hash new credentials with Argon2id (or scrypt), which accepts the full input range above. bcrypt is limited to 72 bytes: a 64-character Unicode password can exceed that. Older libraries silently truncate, and current pyca/bcrypt raises `ValueError`. Keep bcrypt only to verify existing hashes. Store the algorithm with each hash, and re-hash with Argon2id on the next successful login. Legacy hashes were created from at most the first 72 UTF-8 bytes, so verify them by truncating the encoded password to 72 bytes exactly as the old library did. If that historical behavior is unknown, offer a verified reset path instead of locking users out. Re-hash automatically only when the submitted password is shorter than 72 bytes. At 72 bytes or more, the legacy check can't tell the real password from its 72-byte prefix or from a typo past byte 72. Route that user through an authenticated password change or a verified reset before storing an Argon2id hash. Test registration and login with a multibyte password longer than 72 bytes, verify a legacy hash with its original long password, confirm two inputs sharing the first 72 bytes don't silently enroll the second, and confirm that submitting exactly the 72-byte prefix of a longer enrolled password doesn't re-hash.
- Rotate the session ID on login and privilege change. Expire idle sessions.

## Per-stack checks

### Python / FastAPI
```python
# BAD: object fetched by ID alone (CWE-639, API1:2023)
inv = await db.get(Invoice, invoice_id)

# GOOD: scope in the same query; 404 for both missing and foreign
inv = await db.scalar(select(Invoice).where(Invoice.id == invoice_id,
                                            Invoice.tenant_id == caller.tenant_id))
if inv is None:
    raise HTTPException(404)
```
Also check: `yaml.load` without `SafeLoader`, `pickle`/`shelve` on external data, `subprocess(..., shell=True)`, `requests` with `verify=False`, Jinja2 `Environment(autoescape=False)` for HTML, and `os.path.join(base, user_input)` without a `realpath` containment check.

### Java / Spring Boot / Quarkus
- `BeanUtils.copyProperties(requestEntity, entity)` or binding `@RequestBody` straight to a JPA entity is mass assignment (CWE-915). Bind to a request record that lists only editable fields.
- Authorization lives in `SecurityFilterChain` plus method security (`@PreAuthorize`) or Quarkus `@RolesAllowed`/`@Authenticated`. A missing annotation on a new endpoint is a finding.
- Server-side fetches of user URLs (`HttpClient`, `RestClient`, `WebClient`) are SSRF (CWE-918, A01:2025). Template engines rendering user-supplied template source are template injection (CWE-1336).
- Jackson polymorphic typing (`activateDefaultTyping`, `@JsonTypeInfo(use = CLASS)`) on untrusted input is unsafe deserialization (CWE-502).
- CSRF protection may be disabled only for stateless bearer-token APIs, never for cookie sessions.

### TypeScript / React
- `dangerouslySetInnerHTML`, `innerHTML`, `href={userValue}` (`javascript:` URLs) are XSS sinks (CWE-79). Render as text, or sanitize with DOMPurify using an allowlist.
- Tokens in `localStorage` are readable by any XSS. Prefer `HttpOnly; Secure; SameSite` cookies.
- Hiding a button or route in the UI is not authorization. The API must enforce the same rule.
- Secrets in `import.meta.env.VITE_*` ship to every browser.

### Node.js / NestJS
- A new controller or route without `@UseGuards` (or a global `APP_GUARD` plus an explicit `@Public()`) is a missing-authentication finding (A07:2025, API2:2023).
- `ValidationPipe` without `whitelist: true, forbidNonWhitelisted: true` lets clients set unlisted properties. `Object.assign(entity, body)` or `repo.merge(entity, body)` is mass assignment (CWE-915).
- Repository calls by ID alone (`findOneBy({ id })`, `prisma.x.findUnique({ where: { id } })`) on owned data are BOLA (CWE-639).
- Raw SQL built by string interpolation is SQL injection, for example ``query(`SELECT ... ${id}`)`` or ``$queryRawUnsafe(`... ${id}`)``. Prisma's tagged-template ``$queryRaw`...` `` parameterizes automatically. `$queryRawUnsafe` is safe only with a static statement and positional placeholders bound as separate arguments (`$queryRawUnsafe("... WHERE id = $1", id)`). Check how the statement text is built.
- `child_process.exec` with input is command injection. Use `execFile` with an argument array.
- Prototype pollution: merging untrusted JSON into objects (`lodash.merge`, recursive spread) can set `__proto__`. Validate with DTOs first.
- `helmet()` and explicit CORS origins missing on a browser-facing API is A02:2025.

### MongoDB
- A filter object taken from the request (`find(req.body.filter)`, `findOne({ email: body.email })` where `email` can be an object) allows operator injection such as `{"$ne": null}` (CWE-943, A05:2025). Expect allowlisted fields and operators, `sanitizeFilter`, and DTO validation.
- `$where`, `$function`, `$accumulator`, or `mapReduce` with input-derived code is server-side code injection.
- Queries on tenant-owned collections without `tenantId` in the filter are BOLA.

### Oracle, Db2, SQLite
- String-concatenated SQL in PL/SQL `EXECUTE IMMEDIATE`, JDBC, or `ibm_db` calls is SQL injection. Expect bind variables (`:name`, `?`) and `DBMS_ASSERT` for unavoidable dynamic identifiers.
- SQLite with `PRAGMA foreign_keys` left off silently ignores FK constraints that authorization logic may rely on.

### COBOL / mainframe
- Dynamic SQL (`PREPARE`/`EXECUTE IMMEDIATE`) built from input fields is SQL injection. Use host variables or parameter markers.
- Dataset and transaction access must come from the security manager (RACF, ACF2, Top Secret) profiles for the job's user, not from a program-level check alone.
- Copybooks carrying PAN, account numbers, or national IDs: check masking in reports, SYSOUT, and abend dumps, and that test fixtures are sanitized.
- Missing `FILE STATUS` or `SQLCODE` checks that let a failed read continue with stale data are A10:2025 (fail-open).

### Supply chain (A03:2025)
- **New dependency**: confirm the exact name against the intended project (typosquats differ by one letter or swap ecosystems). Check maintainer, age, release history, download count, and source repository.
- **Install scripts** (`postinstall`, `preinstall`, `setup.py` with side effects): read them before allowing.
- **CI actions**: third-party actions pinned to a full commit SHA. Workflow `permissions:` set to least privilege. `actions/checkout` with `persist-credentials: false` where the job doesn't push.
- **Lockfile**: committed, and CI installs with `--locked`, `--frozen-lockfile`, or `npm ci`. A version-range loosening without a lockfile change does not apply a fix.
- **Scanners**: `osv-scanner scan source -r .` covers most ecosystems. Add `pip-audit`, `pnpm audit`, or the OWASP Dependency-Check / `mvn org.owasp:dependency-check-maven:check` per stack. Prioritize advisories on CISA KEV, then by EPSS, then CVSS.
- **Build output**: SBOM (CycloneDX or SPDX, for example via Syft) and build provenance (GitHub artifact attestations / SLSA) for released artifacts.

## Security headers (browser-facing responses)

```python
@app.middleware("http")
async def security_headers(request, call_next):
    response = await call_next(request)
    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; frame-ancestors 'none'; object-src 'none'; base-uri 'self'"
    )
    response.headers["Strict-Transport-Security"] = "max-age=63072000; includeSubDomains"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
    return response
```

CSP `frame-ancestors` replaces `X-Frame-Options`. Tune `script-src` for the app; avoid `'unsafe-inline'`.

## Integration Points

- security-findings-triage for scanner, pentest, and bug bounty findings
- threat-model for designs before implementation
- test-engineer for the regression test attached to each finding
- docs-writer for SECURITY.md and published advisories
