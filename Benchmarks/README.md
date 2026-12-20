# Memory benchmarks

Benchmarks are opt-in checks for memory retrieval. They are outside the normal
test path.

```bash
ARCHON_ENABLE_BENCHMARKS=1 swift test --no-parallel -j 2 \\
  --filter VectorSearchBenchmarkTests
ARCHON_ENABLE_BENCHMARKS=1 swift test --filter ArchonMemoryTests.MemorySearchLatencyTests
```

Compare runs using the same hardware, toolchain, corpus and build
configuration. Report corpus dimensions and recall alongside latency.
