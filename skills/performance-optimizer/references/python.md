# Python performance

Load with the shared process in `agent.md`.

## Profilers
- **Sampling, production-safe**: Python 3.15's built-in `profiling.sampling` (Tachyon). It attaches to a running process with near-zero overhead: `python -m profiling.sampling attach <pid>`, or `run` for a script. On 3.13/3.14 use `py-spy record -o profile.svg --pid <pid>`.
- **Deterministic call counts**: `profiling.tracing` (3.15) or `cProfile` on older versions. It adds overhead, so use it only on a reproduction, not production.
- **Memory**: `tracemalloc` snapshots compared before and after, or `memray` for native allocations.


## N+1 queries (SQLAlchemy 2.x)
```python
from sqlalchemy import select
from sqlalchemy.orm import Session, selectinload

# BAD (sync Session): one query for the page of users, then one per user on .orders
with Session(engine) as session:
    users = session.scalars(select(User).limit(50)).all()
    for u in users:
        total = sum(o.amount for o in u.orders)   # lazy load per user

# GOOD: one query for users plus one batched IN query per relationship level
# (selectinload batches parent IDs, so very large pages issue a few batches).
# It avoids the row explosion that joinedload causes on one-to-many collections.
with Session(engine) as session:
    users = session.scalars(select(User).options(selectinload(User.orders)).limit(50)).all()
```

With `AsyncSession`, a lazy load raises `MissingGreenlet` instead of silently issuing N queries. Load relationships eagerly or with `await session.refresh(obj, ["orders"])`. To catch N+1 regressions, assert a query count for a fixed fixture size (for example, 50 users with 3 orders each takes ≤ 2 statements).



## Memory: stream instead of loading
```python
# BAD: materializes every row
rows = (await session.scalars(select(Record))).all()

# GOOD: server-side cursor in batches
result = await session.stream_scalars(select(Record).execution_options(yield_per=1000))
async for record in result:
    process(record)
```

