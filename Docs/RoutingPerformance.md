# Routing and export checks

Run from the repository root on macOS.

```sh
INFRACANVAS_BENCHMARK=1 swift test --filter RoutingPerformanceTests
INFRACANVAS_BENCHMARK=1 swift test -c release --filter RoutingPerformanceTests
```

The benchmark reports the median of three cold calls to `BoardRouteCache.computeRoutes`. Parsing, diagram construction, drawing and assertions are outside the timer. The grid has ten columns with one adjacent elbow per node after the first. The dense case uses two Terraform families of 200 instances each with a family-wide dependency.

## Phase 4.2 measurements

Local medians in milliseconds, measured on the same Mac before and after the change. Use these as comparison points rather than timing assertions across machines.

| Nodes | Edges | Debug before | Debug after | Release before | Release after |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 50 | 49 | 1.50 | 0.52 | 0.23 | 0.07 |
| 200 | 199 | 19.92 | 4.38 | 2.62 | 0.36 |
| 400 | 399 | 75.80 | 15.17 | 9.71 | 1.00 |
| 1,000 | 999 | 453.39 | 84.50 | 57.51 | 4.43 |
| 400 | 40,000 | 6,296.99 | 50.30 | 896.34 | 15.56 |

During node movement, the cache recalculates incident edges and automatic elbows whose search area intersects the combined old and new obstacle bounds. The dense drag test verifies 200 recalculations against a full rebuild. Interactive routing remains synchronous so drawing and hit testing see the same geometry. Profile drawing separately when investigating frame rates.

Each elbow search grid is limited to 1,024 candidate intersections. The router can try the perimeter around all nearby obstacles. Where no clear route is found it retains the simple elbow fallback, which can cross obstacles.

## PNG limits

The scaled image must fit within 32,768 pixels per side and 256 MiB of raw RGBA data. Encoding and clipboard conversion can require extra memory. Reduce the scale, select a smaller region, or export PDF or SVG for larger diagrams. Selection exports retain board settings and recompute routes for the included nodes.
