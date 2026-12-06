# DuckDB

Load with the shared rules in `agent.md`. Record the DuckDB version (2.x on PyPI as of December 2026) with any result.

### Analytical Queries
```sql
SELECT user_id, order_date, amount,
       sum(amount) OVER (PARTITION BY user_id ORDER BY order_date) AS running_total,
       rank()      OVER (PARTITION BY user_id ORDER BY amount DESC) AS amount_rank
FROM orders;

-- Object storage needs the httpfs extension and a scoped secret
CREATE SECRET analytics_s3 (TYPE s3, PROVIDER credential_chain, SCOPE 's3://analytics-bucket');
SELECT * FROM read_parquet('s3://analytics-bucket/orders/*.parquet');

COPY (SELECT * FROM orders WHERE year = 2026)
TO 'orders_2026' (FORMAT parquet, PARTITION_BY (month));
```

### Python Integration
```python
import duckdb

con = duckdb.connect("analytics.duckdb", read_only=True)
# Application-owned SQL; user-influenced values only as parameters
rows = con.execute("SELECT * FROM orders WHERE amount > ? AND region = ?", [100, region]).fetchall()
```

Don't run user-supplied SQL text. If arbitrary SQL is a product requirement, run it in an isolated process with:
- only the data that user is authorized to see, materialized into its own database file before the sandbox starts. A view over a shared table isn't enough, because the underlying table stays readable. Verify that the worker's connection can't open the shared base data;
- memory, thread, and time limits;
- `SET enable_external_access = false` and then `SET lock_configuration = true`, so the query can't read files, fetch URLs, load extensions, or undo those settings.

Those two settings are one layer. They provide neither tenant authorization nor a resource boundary.

