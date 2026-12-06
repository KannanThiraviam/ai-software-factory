# Oracle Database

Load with the shared rules in `agent.md`. Long-term-support releases in service include 19c and 23ai. Check the deployed release and edition (Enterprise or Standard) first, because online operations and some features need Enterprise Edition. Drivers: `oracledb` (Python, 26.x, thin mode needs no Oracle Client), `oracledb` (Node.js, 26.x), and Oracle JDBC from the project's BOM.

## Queries

```sql
-- Bind variables: safe and plan-cache friendly
SELECT order_id, status, total
FROM   orders
WHERE  tenant_id = :tenant_id AND order_id = :order_id;

-- Keyset pagination (12c+ row limiting clause)
SELECT order_id, created_at
FROM   orders
WHERE  tenant_id = :tenant_id
AND    (created_at < :last_created OR (created_at = :last_created AND order_id < :last_id))
ORDER  BY created_at DESC, order_id DESC
FETCH FIRST 50 ROWS ONLY;
```

Oracle doesn't support `<` on row values such as `(a, b) < (x, y)`, so keyset conditions are written out as above. Back them with an index on `(tenant_id, created_at, order_id)`.

Analyze with `EXPLAIN PLAN FOR ...` plus `SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY)`. For actual row counts, run the statement with the `/*+ GATHER_PLAN_STATISTICS */` hint, then `DBMS_XPLAN.DISPLAY_CURSOR(format => 'ALLSTATS LAST')`.

## Online changes on large, busy tables

Every DDL statement commits implicitly, and a failed migration can leave earlier statements applied. Write each step so it can be rerun, or provide the compensating script.

```sql
-- Fail fast instead of queueing behind long transactions
ALTER SESSION SET DDL_LOCK_TIMEOUT = 5;

-- Enterprise Edition: build without blocking DML; reset parallelism afterwards
CREATE INDEX ix_orders_cust_created ON orders (customer_id, created_at) ONLINE PARALLEL 4;
ALTER INDEX ix_orders_cust_created NOPARALLEL;

-- NOT NULL + DEFAULT is usually metadata-only (11g+; nullable columns with a default since 12c). See the caveats below.
ALTER TABLE orders ADD (status_code VARCHAR2(20) DEFAULT 'NEW' NOT NULL);
```

- The metadata-only default doesn't apply everywhere. Oracle falls back to updating every existing row when the table has a VPD policy and the migration user lacks `EXEMPT ACCESS POLICY`, and for some other table types (see the `ALTER TABLE` restrictions for the deployed release). That turns an instant change into a long, locking one. Check eligibility under the actual migration identity and rehearse on populated data.
- `ONLINE` index builds and `PARALLEL` require Enterprise Edition. On Standard Edition, plan a maintenance window.
- Avoid `NOLOGGING` unless the DBA has accounted for Data Guard standbys and backup recovery.
- To test an index's effect before the optimizer uses it everywhere, create it `INVISIBLE` and enable it per session with `ALTER SESSION SET OPTIMIZER_USE_INVISIBLE_INDEXES = TRUE`.
- For restructuring a large table (type change, partitioning), use `DBMS_REDEFINITION` rather than copy-and-rename.
- With Flyway or Liquibase, each Oracle migration should hold related DDL that is safe to rerun. Flyway can't roll back a half-applied Oracle migration.

## Row-level security

Virtual Private Database (`DBMS_RLS.ADD_POLICY`) appends a tenant predicate to every query on a table. Set the tenant in an application context per request. As with PostgreSQL RLS, it backs up the application filter; it doesn't replace it. Accounts with `EXEMPT ACCESS POLICY` bypass it, so the application user must not have that privilege.

## Testing

For 23ai targets, use the `gvenzl/oracle-free` image with a pinned tag through Testcontainers (Java `oracle-free` module, Node/Python generic container). There is no 19c image in that family. For 19c targets, use an approved, licensed 19c image (built from Oracle's official container build files or pulled from Oracle Container Registry), or a shared 19c test instance. Check Oracle's licensing feature matrix for the pinned Free release before assuming a feature is present or absent. Run checks of edition-specific features on an edition that has them. Startup is slow, so share one container per test run.
