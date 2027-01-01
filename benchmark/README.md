# Performance benchmarks

Your touches are recorded once on a real phone. The computer replays the same
touches later, so two versions of the app can be compared fairly.

Connect the phone with a cable, unlock it and hold it upright. The equations
saved on the phone are not touched.

## Commands

```bash
dart benchmark/tool.dart record
```

Shows what to do for each scenario, records it, and replays it once to check
that the recording works. Run it again to go on with what is missing, or name
a scenario to record it again. Needed once per kind of phone, and again when
buttons or cards move.

```bash
dart benchmark/tool.dart measure
```

Replays every scenario five times and saves the results in `results/`.

```bash
dart benchmark/tool.dart compare
```

Compares the two newest results.

```bash
dart benchmark/tool.dart versus <commit>
```

Runs a commit and the current code in turns, which is the fairest comparison.

`long` looks for slowdown and memory growth, `startup` times how long the app
takes to open, and `inspect <scenario>` replays with DevTools open. Any command
takes scenario names to limit it, and `--runs=<n>`.

## History

Every command that measures adds a new file to `results/<system>/`, and never
replaces or removes one. Each file has the commit, the phone system, the
equations and every single run. Commit them, and the history stays with the code.
`recordings/trials/` holds the touches of early trials, whose results say so in
their `note`.

## Reading the results

- **Calculating** is work on the UI thread, **drawing** is work on the raster
  thread. At 120 Hz each has 8.3 ms per frame.
- **Wait for a new 3D graph** is the time from a change until the graph that
  includes it is on screen. Frames can be smooth while this is long.
- **Wait for new 2D lines** is the same for 2D graphs that are not simple curves.
  Until then the previous lines move with the graph.
- **Drawing 2D lines** included finding them in results from before
  **Finding 2D lines** was measured.
- **SLOWER** or **faster** means that the median changed by more than 10% and by
  more than twice the difference between repeated runs.
- The timeline of the latest run is in `build/benchmark/`. Open it at
  https://ui.perfetto.dev.

Replayed touches skip the touchscreen itself, so its delay is not included.
