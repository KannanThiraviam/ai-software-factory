# Frontend performance (React / TypeScript)

Load with the shared process in `agent.md`.

- Core Web Vitals from real users (the `web-vitals` library or RUM) at the 75th percentile: LCP, INP (which replaced FID in March 2024), and CLS.
- React DevTools Profiler for unnecessary re-renders. The React Compiler, when the project enables it, removes most manual `useMemo`/`useCallback` needs.
- Lighthouse or a DevTools performance trace for lab diagnosis. Lab numbers don't replace field data.
- Bundle size: inspect the production build output, and lazy-load routes with `React.lazy`.

