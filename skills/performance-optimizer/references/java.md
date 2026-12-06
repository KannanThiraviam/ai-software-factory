# Java performance (Spring Boot / Quarkus on Java 25)

Load with the shared process in `agent.md`.

## Profilers
- **JDK Flight Recorder**: `jcmd <pid> JFR.start duration=60s filename=app.jfr`, then open it in JDK Mission Control. It is low overhead and safe in production.
- **async-profiler** for CPU and allocation flame graphs: `asprof -d 30 -e cpu -f cpu.html <pid>`.
- **Microbenchmarks**: JMH only. Hand-written timing loops on the JVM measure JIT warm-up, not the code.
- **GC**: log with `-Xlog:gc*:file=gc.log`, and check pause times before tuning heap flags.


## N+1 queries

In JPA/Hibernate, use a fetch join or `@EntityGraph` for the specific query, and enable SQL logging with statement counts in tests to catch regressions.
