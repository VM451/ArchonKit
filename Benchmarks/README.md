# ArchonKit benchmarks

Benchmarks are opt-in development checks for contributors changing memory,
vector retrieval, or model-preparation paths. They are not required for normal
package use and are kept out of the default build and test path.

## Vector search kernel

```bash
ARCHON_ENABLE_BENCHMARKS=1 swift test --no-parallel -j 2 --disable-sandbox \
  --filter VectorSearchBenchmarkTests
```

This exercises the Accelerate-backed cosine similarity kernel used by the
vector path. It is a focused kernel check, not a product-wide performance
guarantee.

## Memory search latency gate

```bash
ARCHON_ENABLE_BENCHMARKS=1 swift test \
  --filter ArchonMemoryTests.MemorySearchLatencyTests
```

Use the same machine, toolchain, corpus, and build configuration when comparing
runs. Report hardware, OS, toolchain, corpus dimensions, and recall alongside
any latency number.

## Model preparation measurements

```bash
swift run archon-model benchmark path/to/archon-model.json --artifact path/to/model.aimodel
```

The command measures validated preparation and unload samples for a runnable
artifact. It does not fabricate token-throughput claims.

## Reporting rules

- Keep benchmarks opt-in so ordinary builds and CI stay bounded.
- Treat results as evidence for the tested workload only.
- Do not compare dense-vector and sparse-text rows as if they were the same
  retrieval operation.
- Do not turn one device result into a platform-wide promise.

Package verification status lives in [`VERIFICATION_REPORT.md`](../VERIFICATION_REPORT.md).
