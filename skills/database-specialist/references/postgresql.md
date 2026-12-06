# PostgreSQL

Load with the shared rules in `agent.md`. Match the production major (19 is the newest GA as of December 2026).

### Schema Design
```sql
CREATE TABLE users (
    id          UUID PRIMARY KEY DEFAULT uuidv7(),   -- PostgreSQL 18+; use gen_random_uuid() on older servers
    tenant_id   UUID NOT NULL REFERENCES tenants(id),
    email       TEXT NOT NULL CHECK (length(email) <= 254),
    name        TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 100),
    metadata    JSONB NOT NULL DEFAULT '{}',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, email)          -- the constraint creates its own index; don't add a duplicate
);

CREATE INDEX idx_users_tenant_created ON users (tenant_id, created_at DESC);
CREATE INDEX idx_users_metadata ON users USING GIN (metadata jsonb_path_ops);
```

`uuidv7()` is time-ordered, so inserts land at the right edge of the B-tree instead of random pages. Lead composite indexes with `tenant_id` when every query is tenant-scoped. That matches the access pattern and keeps one tenant's scan from reading another's rows.

### Row-level security as a backstop
```sql
ALTER TABLE users ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON users
    USING (tenant_id = current_setting('app.tenant_id')::uuid);
-- The application sets app.tenant_id per transaction with SET LOCAL.
-- The table owner bypasses RLS unless FORCE ROW LEVEL SECURITY is set; the app role must not own the table.
```

RLS is defense in depth. The application query still filters by tenant.

### Query Optimization
```sql
WITH monthly_stats AS (
    SELECT date_trunc('month', created_at) AS month,
           count(*)          AS order_count,
           sum(total_amount) AS revenue
    FROM orders
    WHERE tenant_id = $1
      AND created_at >= now() - INTERVAL '12 months'
    GROUP BY 1
)
SELECT month, order_count, revenue,
       sum(revenue) OVER (ORDER BY month) AS cumulative_revenue
FROM monthly_stats;

-- Analyze with real parameters on production-like data volume
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM orders WHERE tenant_id = $1 AND user_id = $2;
```

`EXPLAIN ANALYZE` executes the statement. Wrap data-modifying statements in `BEGIN; ... ROLLBACK;`.

### Index Strategies
```sql
-- Partial index for filtered queries
CREATE INDEX idx_orders_pending ON orders (created_at) WHERE status = 'pending';

-- Composite index: equality columns first, then range/sort columns
CREATE INDEX idx_orders_user_date ON orders (tenant_id, user_id, created_at DESC);

-- Covering index to enable index-only scans
CREATE INDEX idx_orders_summary ON orders (user_id) INCLUDE (status, total_amount);
```

## Migration safety (populated tables)

Every statement in a migration takes a lock. On a busy table, a migration waiting for an `ACCESS EXCLUSIVE` lock queues every later query behind it. Use expand → migrate → contract so each deploy stays compatible with the previous application version.

| Change | Unsafe | Safe pattern |
|--------|--------|--------------|
| Add index | `CREATE INDEX` (blocks writes) | `CREATE INDEX CONCURRENTLY` outside a transaction. A failed build leaves an `INVALID` index with the same name: drop it, then retry. Don't use `IF NOT EXISTS`, which would skip creation and report success |
| Add NOT NULL column | Add with volatile default on old versions | `ADD COLUMN ... NULL`, backfill in batches, then `SET NOT NULL` after a validated `CHECK (col IS NOT NULL) NOT VALID` |
| Add foreign key / check | Plain `ADD CONSTRAINT` (full scan under lock) | `ADD CONSTRAINT ... NOT VALID`, then `VALIDATE CONSTRAINT` separately |
| Rename/drop column | Same deploy as the code change | Stop reading it in release N, drop it in release N+1 |
| Change column type | `ALTER TYPE` that rewrites the table | New column, dual-write, backfill, switch reads, drop old |

Set a lock timeout so a blocked migration fails fast instead of stalling traffic:

```sql
SET lock_timeout = '3s';
SET statement_timeout = '15min';
```

### Alembic (Python)
```python
from alembic import op

def upgrade():
    # CONCURRENTLY can't run inside a transaction block.
    with op.get_context().autocommit_block():
        op.create_index(
            "idx_orders_tenant_created", "orders", ["tenant_id", "created_at"],
            postgresql_concurrently=True,
        )

def downgrade():
    with op.get_context().autocommit_block():
        op.drop_index("idx_orders_tenant_created", table_name="orders",
                      postgresql_concurrently=True)
```

After the migration, confirm the index is valid before recording success:

```sql
SELECT c.relname, i.indisvalid
FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
WHERE c.relname = 'idx_orders_tenant_created';
```

### Flyway (Spring Boot or Quarkus)
```sql
-- V42__orders_tenant_created_idx.sql  (only the concurrent statement in this migration)
CREATE INDEX CONCURRENTLY idx_orders_tenant_created ON orders (tenant_id, created_at);
```

Set the lock timeout on the migration connection rather than in the script, for example `flyway.initSql=SET lock_timeout = '3s'`. A `SET` mixed into the same script can make Flyway treat it as a mixed transactional/non-transactional migration and reject it.

The statement must run outside a transaction. Confirm how the project's Flyway version handles that, either by automatically detecting the non-transactional statement or through a per-script `executeInTransaction=false` configuration for this file. Separately, Flyway's PostgreSQL advisory lock can block a concurrent index build. Set `flyway.postgresql.transactional.lock=false` (or the equivalent for the project's Flyway version), and check the migration log and `indisvalid` afterwards. Liquibase uses `runInTransaction="false"` on the changeset for the same reason. Test the migration against a restored copy or a Testcontainers database seeded with realistic row counts, and record its duration.

