# Node.js / TypeScript backend performance (NestJS)

Load with the shared process in `agent.md`. Node.js runs JavaScript on one thread per process. CPU-heavy work in a request handler blocks every other request on that process, so the first question for any latency problem is whether the event loop is blocked.

## Event loop health

```typescript
import { monitorEventLoopDelay } from "node:perf_hooks";

const h = monitorEventLoopDelay({ resolution: 20 });
h.enable();
setInterval(() => {
  // Export as metrics; p99 above ~100 ms means something is blocking the loop
  metrics.gauge("eventloop_delay_p99_ms", h.percentile(99) / 1e6);
  h.reset();
}, 10_000).unref();
```

The OpenTelemetry Node.js runtime metrics instrumentation reports event loop delay and utilization too. Prefer it if the project already exports OTel metrics.

## Profilers

- **CPU, built in**: `node --cpu-prof dist/main.js` writes a `.cpuprofile` on exit. Open it in Chrome DevTools (Performance tab) or VS Code. For a running process, start with `--inspect=127.0.0.1:9229` and record in DevTools. Bind to localhost only, because the inspector gives code execution to anyone who can connect.
- **Flame graphs**: `0x dist/main.js` under load.
- **Memory**: take heap snapshots on a disposable replica with memory headroom, never the only instance serving traffic. Writing a snapshot pauses the main thread and can need about twice the current heap. On Linux, start with `--heapsnapshot-signal=SIGUSR2` and send `kill -USR2 <pid>` twice under load. On any platform, call `v8.writeHeapSnapshot()` from a guarded admin hook, or use the inspector. Compare the two snapshots in DevTools (Memory tab, comparison view). Growth in retained `Map`, closure, or listener counts points to the leak. Snapshots contain request data, so handle them as sensitive.
- **Async waits**: when latency is high but CPU is low, trace with OpenTelemetry (`@opentelemetry/auto-instrumentations-node`) to find the slow downstream call or pool wait.

## Common fixes

| Symptom | Likely cause | Fix |
|---------|--------------|-----|
| All requests slow together | Sync CPU work or sync I/O (`fs.readFileSync`, `JSON.parse` of huge bodies, `bcrypt`/`argon2` sync variants, big regex) | Use async APIs. Move CPU work to `worker_threads` (e.g. Piscina) or a queue. Cap body size |
| p99 spikes every few seconds | GC pauses from large allocations | Stream large payloads, avoid building huge arrays, and check `--max-old-space-size` against container memory |
| Throughput flat as load rises | One process per container using one core | Run one process per core (replicas or Node cluster), or scale out pods |
| Slow DB-backed endpoints | N+1 in TypeORM/Prisma relations | TypeORM `relations`/`leftJoinAndSelect` for the specific query. Prisma `include`/`select` with only needed fields. Assert query counts in tests |
| Memory grows steadily | Listeners or caches without bounds | `lru-cache` with `max`, remove listeners, and check request-scoped providers in NestJS (`Scope.REQUEST` re-instantiates per request) |

## NestJS specifics

- Request-scoped providers (`Scope.REQUEST`) propagate up the injection chain and create objects per request. Use singleton scope plus `AsyncLocalStorage` (for example `nestjs-cls`) for request context.
- The Fastify adapter has lower per-request overhead than Express. Switch only when profiling shows framework overhead matters, since middleware compatibility differs.
- Use a structured logger with async transport (`nestjs-pino`). Synchronous console logging on hot paths blocks the loop.
