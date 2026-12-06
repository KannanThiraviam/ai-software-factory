# MongoDB

Load with the shared rules in `agent.md`. MongoDB 9.0 (September 2026) is the current release; 8.x remains common. Drivers as of December 2026:
- Node.js: `mongodb` 7.x, and Mongoose 9.x on top of it.
- Python: PyMongo 4.x. It includes the async API (`AsyncMongoClient`) that replaced Motor.
- Java: the driver from the project's BOM.

## Operator injection (NoSQL injection)

A filter built from a client object lets the client send operators. `{"password": {"$ne": null}}` matches any user, and `$where` or `$function` run JavaScript on the server. Build filters in code from validated scalar values.

```typescript
// BAD: client controls operators and fields
const products = await Product.find(JSON.parse(req.query.filter));

// GOOD: allowlisted fields and operators, typed values, tenant forced from the token
import mongoose from "mongoose";

const ALLOWED = new Map([["category", "string"], ["price", "number"]]);          // Map: no inherited keys
const OPS = new Map([["lt", "$lt"], ["lte", "$lte"], ["gt", "$gt"], ["gte", "$gte"], ["eq", "$eq"]]);

function buildFilter(input: Record<string, unknown>, tenantId: string) {
  const filter: Record<string, unknown> = { tenantId: { $eq: tenantId } };
  for (const [field, cond] of Object.entries(input)) {
    const type = ALLOWED.get(field);
    if (!type) throw new BadRequestException(`Unsupported field: ${field}`);
    if (typeof cond === type) { filter[field] = cond; continue; }        // sanitizeFilter keeps plain values
    if (typeof cond !== "object" || cond === null || Array.isArray(cond)) throw new BadRequestException(`Bad value for ${field}`);
    const entries = Object.entries(cond);
    if (entries.length === 0) throw new BadRequestException(`Empty condition on ${field}`);
    const ops: Record<string, unknown> = {};
    for (const [op, v] of entries) {
      const mongoOp = OPS.get(op);
      if (!mongoOp || typeof v !== type) throw new BadRequestException(`Bad condition on ${field}`);
      ops[mongoOp] = v;
    }
    // Operators we built from validated entries; trusted() exempts only this object from sanitizeFilter
    filter[field] = mongoose.trusted(ops);
  }
  return filter;
}
```

Test a valid range query (`{"price": {"lt": 20}}`) with `sanitizeFilter` actually enabled, plus an injected operator, an unknown field, an inherited key such as `toString`, and an empty condition.

Add these layers as well:
- `mongoose.set("sanitizeFilter", true)` wraps any `$`-prefixed key in a client value in `$eq`. Pass `trusted()` for operators your own code adds.
- Set `strictQuery: "throw"` on these models. With `strictQuery: true`, a filter path missing from the schema is silently dropped, so a misspelled `tenantId` would widen the query to every tenant. Declare `tenantId` as a required, indexed path, and test that a filter on an undeclared path fails.
- Set `security.javascriptEnabled: false` on the server when no feature needs `$where`, `$function`, or `$accumulator`.
- Validate request bodies with DTOs, so a field expected to be a string can't arrive as an object.

## Login lookup

Prerequisite: email must be globally unique (a unique index on `email`). If accounts are tenant-scoped with per-tenant unique emails, as in the PostgreSQL example, resolve the tenant from trusted context first (subdomain, SSO issuer) and query `{ tenantId, email }` against a compound unique index. Test two tenants with the same email.

```typescript
const user = await User.findOne({ email: { $eq: dto.email } }).select("+passwordHash");
const ok = await argon2.verify(user?.passwordHash ?? DUMMY_ARGON2_HASH, dto.password);  // constant work when missing
if (!user || !ok) throw new UnauthorizedException();
```

Hash new passwords with Argon2id (see security-auditor for the NIST 800-63B-4 rules). Rate-limit the route.

## Schema and indexes

- Enforce shape on the server with `$jsonSchema` collection validation (`validationAction: "error"`), not only in Mongoose.
- **Index order follows ESR**: Equality fields first (`tenantId`), then Sort, then Range: `{ tenantId: 1, createdAt: -1, price: 1 }`.
- Confirm index use with `explain("executionStats")`: `totalDocsExamined` close to `nReturned`, and no `COLLSCAN`.
- Build indexes through a migration or deploy step, not `autoIndex`/`syncIndexes()` at application startup in production. MongoDB 9.0 has a known issue where `listIndexes` reports collation locale "simple" at FCV 9.0, which can make Mongoose `syncIndexes()` drop and rebuild indexes.

## Multi-document transactions

Transactions require a replica set or sharded cluster. Keep them short. MongoDB 9.0 caps concurrent multi-document transactions (`maxConcurrentMultiDocumentTransactions`, default 10,000) and returns `TooManyOpenTransactions` beyond it. Retry on `TransientTransactionError` using the driver's `withTransaction` helper.

## Memory limits (9.0)

By default, a single operation may use the greater of 1 GB and 20% of the memory available to the server process. Beyond that it fails with `ExceededMemoryLimit`. `QueryExceededMemoryLimitNoDiskUseAllowed` means a spill-capable stage (sort, group) needed disk but wasn't allowed it. `allowDiskUse: true` lets those stages spill. It doesn't lift the operation-wide limit, so first add an index for the sort or filter earlier.

## Schema changes on populated collections

There's no schema DDL. Changes are application-level, and the order matters, because writers still on the old shape would recreate old documents behind the backfill:
1. Deploy readers that accept both shapes, using a `schemaVersion` field.
2. Switch every writer to the new shape (or dual-write), and wait until no instance of the old writer version is running.
3. Backfill in batches with `bulkWrite`, throttled, and resumable by `_id` range. Update conditionally so documents rewritten by new writers are left alone. The old-shape predicate must include documents written before `schemaVersion` existed: `{ $or: [{ schemaVersion: { $exists: false } }, { schemaVersion: { $lt: 2 } }] }`.
4. Verify that zero documents match that same predicate. The migration test seeds an unversioned document and a version-1 document.
5. Remove old-shape reads in a later release.

Test with Testcontainers' MongoDB module (a replica set when transactions are involved) at the production major. `mongodb-memory-server` is fine for fast unit tests, but pin its binary version to production.
