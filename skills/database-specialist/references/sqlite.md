# SQLite

Load with the shared rules in `agent.md`. SQLite 3.54 is the current release. The library version bundled with Python or `better-sqlite3` may be older: check `sqlite3.sqlite_version` or `SELECT sqlite_version()` before relying on a feature.

Good fits: embedded and desktop apps, CLIs, edge devices, single-node services with modest write rates, and test fixtures for SQLite-backed apps. It's a poor stand-in for PostgreSQL, Oracle, or Db2 in tests (see `agent.md`).

## Connection setup

These settings are per connection, so apply them every time a connection opens:

```python
import sqlite3

# autocommit=True (Python 3.12+): no implicit transaction is open, so the pragmas below take effect.
# (foreign_keys is a no-op inside a transaction, and journal_mode can't change inside one.)
con = sqlite3.connect("app.db", timeout=5.0, autocommit=True)
con.execute("PRAGMA foreign_keys = ON")     # OFF by default: without it FK constraints are ignored
mode = con.execute("PRAGMA journal_mode = WAL").fetchone()[0]   # returns the resulting mode
con.execute("PRAGMA busy_timeout = 5000")   # wait for the write lock instead of failing at once
con.execute("PRAGMA synchronous = NORMAL")  # safe with WAL; FULL for maximum durability
# Runtime checks, not assert (python -O strips asserts)
if mode.lower() != "wal" or con.execute("PRAGMA foreign_keys").fetchone()[0] != 1:
    raise RuntimeError(f"SQLite setup failed: journal_mode={mode}")

def write_tx(con: sqlite3.Connection, work) -> None:
    """Explicit write transaction; takes the write lock up front."""
    con.execute("BEGIN IMMEDIATE")
    try:
        work(con)
        con.execute("COMMIT")      # in autocommit=True mode, con.commit() does nothing
    except BaseException:
        con.execute("ROLLBACK")
        raise
```

```typescript
// Node.js: better-sqlite3 (synchronous API, fast for single-process use)
import Database from "better-sqlite3";
const db = new Database("app.db");
db.pragma("foreign_keys = ON");
db.pragma("journal_mode = WAL");
db.pragma("busy_timeout = 5000");
const getOrder = db.prepare("SELECT * FROM orders WHERE tenant_id = ? AND id = ?");
const order = getOrder.get(tenantId, orderId);
```

## Schema

```sql
CREATE TABLE orders (
    id         TEXT PRIMARY KEY,
    tenant_id  TEXT NOT NULL REFERENCES tenants(id),
    total      INTEGER NOT NULL CHECK (total >= 0),   -- store money as integer minor units
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;                                              -- 3.37+: enforce declared column types

CREATE INDEX ix_orders_tenant_created ON orders (tenant_id, created_at);
```

Without `STRICT`, SQLite accepts any value in any column (type affinity). Use `EXPLAIN QUERY PLAN` to confirm index use.

## Concurrency

There is one writer at a time per database file. Keep write transactions short. Use `BEGIN IMMEDIATE` (as in `write_tx` above, on a connection with no transaction open) for read-then-write transactions, so they take the write lock up front instead of failing with `SQLITE_BUSY` at commit. Don't put the database file on a network filesystem: locking there is unreliable.

## Migrations

`ALTER TABLE` supports these changes directly, so check the runtime's SQLite version first:
- adding columns;
- renaming tables and columns (columns since 3.25);
- dropping columns (3.35+, with restrictions);
- adding and removing `NOT NULL` and `CHECK` constraints (3.53+).

Other changes, such as altering a column type or a foreign key, use the documented rebuild procedure:
1. Record every dependent object: `SELECT type, name, sql FROM sqlite_schema WHERE tbl_name = 'orders'`, plus views and triggers in other tables that reference it.
2. Turn off foreign keys (`PRAGMA foreign_keys = OFF`, outside a transaction), then `BEGIN`.
3. Drop the views that reference the table, and the triggers on **other** tables that reference it. Either can make the later rename fail schema validation, and recreating them later would collide with the survivors.
4. Create the new table, copy the rows, drop the old table (this also drops its indexes and triggers), and rename the new one.
5. Recreate the indexes, triggers (the table's own and the external ones), and views from step 1. Test with a trigger on a second table that reads `orders`, and check that it still works after the migration.
6. Run `PRAGMA foreign_key_check`. If it returns **any** rows, `ROLLBACK`. Running it doesn't block a commit by itself.
7. `COMMIT`. On commit **and** on rollback, run `PRAGMA foreign_keys = ON` (or close that connection), so a reused connection never keeps enforcement off.

DDL is transactional, so a failed migration rolls back cleanly. Alembic needs `render_as_batch=True` to generate these rebuilds.

## Backups

Use the online backup API (`con.backup(dest)` in Python, `db.backup()` in better-sqlite3) or `VACUUM INTO 'backup.db'`. Copying the file while it's open can capture an inconsistent state, especially in WAL mode.
