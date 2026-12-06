# COBOL batch performance

Load with the shared process in `agent.md`.

Compare CPU time and elapsed time per step from the job's SMF/accounting records or the scheduler's job statistics. Check I/O counts (EXCPs) and buffer settings (`BUFNO`, VSAM `BUFND`/`BUFNI`), and whether SORT or Db2 access paths changed (`EXPLAIN` into `PLAN_TABLE`). Measure with the same input volume on the approved host.

