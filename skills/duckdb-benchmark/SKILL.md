---
name: duckdb-benchmark
description: Benchmark DuckDB queries for performance. Reports execution time, rows scanned, and Parquet pushdown efficiency.
disable-model-invocation: true
---

# DuckDB Benchmark Skill

Run DuckDB queries with performance timing and analysis.

## Procedure

Use the project's DuckDB environment, its documented database path, and a read-only connection. Capture the query, parameters, dataset size, DuckDB version, and warm or cold cache conditions. Start with EXPLAIN. Use EXPLAIN ANALYZE on a bounded, read-only workload to collect actual operator timings and scan cardinalities.

Measure wall time separately when client fetch or result materialization matters. Distinguish rows returned from rows scanned. Report which filters and projections reached the scan, the slowest operator, and the evidence for the proposed change. Compare against the same workload and the project's performance budget.

Record the DuckDB package and Python minor from the benchmark environment alongside query timings.
