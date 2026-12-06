# Database performance

Load with the shared process in `agent.md`. Find the expensive statements across the workload first, then read the plan of each one with real parameters on production-like data volume. Schema and index changes go through database-specialist's migration rules.

| Engine | Workload view (top statements) | Plan | Actual per-operator rows |
|--------|--------------------------------|------|--------------------------|
| PostgreSQL | `pg_stat_statements` | `EXPLAIN` | `EXPLAIN (ANALYZE, BUFFERS)` |
| Oracle | AWR/ASH reports (Diagnostics Pack license), or `V$SQL` ordered by `ELAPSED_TIME` | `EXPLAIN PLAN` + `DBMS_XPLAN.DISPLAY` | `/*+ GATHER_PLAN_STATISTICS */`, then `DBMS_XPLAN.DISPLAY_CURSOR(format => 'ALLSTATS LAST')` |
| Db2 LUW | `MON_GET_PKG_CACHE_STMT` | `EXPLAIN` + `db2exfmt` (estimates) | Section actuals from an activity event monitor |
| Db2 z/OS | Statement cache / accounting traces (site tooling) | `EXPLAIN` into `PLAN_TABLE` (estimates) | Site monitoring tools; static packages keep their bind-time path unless `REOPT` applies |
| SQLite | Application timing (no server-side stats) | `EXPLAIN QUERY PLAN` | Builds with `SQLITE_ENABLE_STMT_SCANSTATUS`: `.scanstats on` in the CLI. Otherwise time the statement with representative data |
| MongoDB | Database profiler (`db.setProfilingLevel(1, { slowms: 100 })`), `$queryStats` | `explain("queryPlanner")` | `explain("executionStats")` |
| Redis / Valkey | `SLOWLOG GET`, `LATENCY DOCTOR`, `INFO commandstats` | n/a | n/a. Look for O(N) commands (`KEYS`, big `HGETALL`, `SMEMBERS`) on hot paths |

## PostgreSQL

```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM orders WHERE tenant_id = $1 AND user_id = $2;
-- Top statements by total time across the workload
SELECT query, calls, mean_exec_time, total_exec_time
FROM pg_stat_statements ORDER BY total_exec_time DESC LIMIT 20;
```

`EXPLAIN ANALYZE` executes the statement. Wrap data-modifying statements in `BEGIN; ... ROLLBACK;`.

## What to look for in any plan

- A full scan (`Seq Scan`, `TABLE ACCESS FULL`, `TBSCAN`, `SCAN table`, `COLLSCAN`) on a large table for a selective filter means a missing or unusable index. Check that the leading index column matches the equality filter, which is usually `tenant_id`.
- Estimated rows far from actual rows means stale statistics: `ANALYZE` (PostgreSQL, SQLite), `DBMS_STATS.GATHER_TABLE_STATS` (Oracle), `RUNSTATS` (Db2).
- Sorts or hash operations spilling to disk need either an index that provides the order, or a smaller working set.
- In MongoDB, compare `totalDocsExamined` with `nReturned`. A large ratio means the index doesn't cover the filter. Check index order against ESR (equality, sort, range).
- Many identical statements per request means N+1. Fix it in the ORM layer (see the stack file).

## Connection pools

Size pools from the database's capacity, not the application's thread count. Time spent waiting for a pool connection shows up as application latency with idle database CPU. Measure pool wait time (HikariCP metrics, SQLAlchemy pool events, `pg_stat_activity` / `V$SESSION` counts) before raising pool size.
