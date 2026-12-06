# Redis and Valkey

Load with the shared rules in `agent.md`. Redis 8 (AGPLv3/RSALv2/SSPLv1) and Valkey 9 (BSD) share the protocol and commands used here.

The client code is the same for Redis and Valkey (`redis-py`, Lettuce, Jedis, or the Valkey GLIDE client).

### Cache-aside with safe values
```python
import asyncio
import json
import logging
import secrets
import redis.asyncio as redis
from redis.exceptions import RedisError

logger = logging.getLogger(__name__)

class Cache:
    def __init__(self, url: str):
        self.r = redis.from_url(url, decode_responses=True)

    async def get_json(self, key: str):
        raw = await self.r.get(key)
        return json.loads(raw) if raw else None

    async def set_json(self, key: str, value, ttl: int):
        await self.r.set(key, json.dumps(value), ex=ttl)

def _gen_key(tenant_id: str, user_id: str) -> str:
    return f"t:{tenant_id}:user:{user_id}:profile:gen"

async def get_user_profile(cache: Cache, db, tenant_id: str, user_id: str) -> UserProfile | None:
    # Read the generation BEFORE the database. If a writer bumps it meanwhile, this reader
    # publishes under the old generation, which no later reader looks up: no stale restore.
    gk = _gen_key(tenant_id, user_id)
    # A missing generation (never set, or evicted) gets a fresh random token, never a guessable "0",
    # so an evicted generation can't make an old cached profile current again.
    await cache.r.set(gk, secrets.token_hex(8), nx=True)
    gen = await cache.r.get(gk)
    if gen is None:
        # Evicted between SET NX and GET: no safe key to use, so bypass the cache for this read
        user = await user_repo.get_for_tenant(db, user_id, tenant_id)
        return UserProfile.model_validate(user) if user else None
    key = f"t:{tenant_id}:user:{user_id}:profile:v1:g{gen}"   # tenant in the key; v1 = schema version
    if (cached := await cache.get_json(key)) is not None:
        return UserProfile.model_validate(cached)
    user = await user_repo.get_for_tenant(db, user_id, tenant_id)
    if user is None:
        return None
    profile = UserProfile.model_validate(user)           # explicit public fields only, never the ORM row
    await cache.set_json(key, profile.model_dump(mode="json"), ttl=600)
    return profile

async def on_profile_written(cache: Cache, tenant_id: str, user_id: str) -> None:
    """Call after the database commit. Old-generation keys simply expire by TTL."""
    for attempt in range(3):
        try:
            await cache.r.set(_gen_key(tenant_id, user_id), secrets.token_hex(8))   # new token = new generation
            return
        except RedisError:
            await asyncio.sleep(0.05 * (attempt + 1))
    # Still failing: readers may serve the old profile until its TTL (600 s) expires.
    # Record it so the bound is visible, or enqueue a retry from an outbox.
    logger.warning("profile cache invalidation failed tenant=%s", tenant_id)
```

When invalidation fails, staleness is bounded by the TTL counted from the last cache fill. A reader that loaded the old row before the commit can fill the cache afterwards, so the old profile can be served for up to 600 seconds after that fill. Retry failed invalidations from an outbox if that is too long.

Test the race directly: a reader loads from the database, a writer commits and calls `on_profile_written`, then the reader publishes. The next read must return the new profile.

Rules:
- Cache a purpose-built DTO, never an ORM row. Password hashes, tokens, and internal flags must not land in the cache.
- Put the tenant in the key so a key-construction bug can't serve one tenant's data to another.
- Invalidate by bumping the generation after commit, as above. Deleting the key alone lets a slow reader write the old value back for a full TTL. If brief staleness is acceptable, plain delete is fine when you state the bound correctly: "up to the TTL after the last cache fill". A delayed reader can refill the old value after the delete, so the bound isn't measured from the write. Avoid pattern deletes on hot paths. If you must, iterate with `SCAN`, never `KEYS`.
- For expensive keys under heavy load, prevent a stampede with a short lock (`SET key:lock 1 NX EX 10`) or early probabilistic refresh.

### Session Storage
```python
import secrets
from datetime import UTC, datetime

async def create_session(cache: Cache, user_id: str) -> str:
    session_id = secrets.token_urlsafe(32)              # 256 bits from the OS CSPRNG
    await cache.set_json(
        f"session:{session_id}",
        {"user_id": user_id, "created_at": datetime.now(UTC).isoformat()},
        ttl=8 * 3600,
    )
    return session_id

# Consume the old ID and issue its successor in one atomic step. Returns 0 when the old ID
# was already consumed or expired, so a second concurrent rotation gets nothing.
ROTATE = """
if redis.call('GETDEL', KEYS[1]) == false then return 0 end
redis.call('SET', KEYS[2], ARGV[1], 'EX', ARGV[2])
return 1
"""

async def rotate_session(cache: Cache, old_id: str, authenticated_user_id: str) -> str | None:
    """Replace an existing session after login or privilege change (prevents session fixation).

    The identity comes from the authentication result, never from the old session.
    For a fresh login with no prior session, call create_session directly.
    """
    new_id = secrets.token_urlsafe(32)
    value = json.dumps({"user_id": authenticated_user_id, "created_at": datetime.now(UTC).isoformat()})
    ok = await cache.r.eval(ROTATE, 2, f"session:{old_id}", f"session:{new_id}", value, 8 * 3600)
    return new_id if ok == 1 else None     # None: reject the request and require re-authentication
```

In Redis Cluster or Valkey cluster mode, both keys must hash to the same slot or the script fails with `CROSSSLOT`. Session IDs are random, so give them a shared routing part. For example, issue IDs as `<shard>.<random>` with a small fixed shard count, keep the shard when rotating, and key sessions as `session:{<shard>}:<random>`. On a single node this doesn't apply. Test that:
- the old ID is rejected after rotation;
- two concurrent rotations of one old ID produce exactly one success, one `None`, and one usable successor.

Require authentication (`requirepass` or ACL users) and TLS on any non-local Redis/Valkey, and never expose it to the internet.

