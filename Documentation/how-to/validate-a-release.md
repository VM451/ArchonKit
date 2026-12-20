# Validate a package change

From the repository root, use Xcode 27 or later and Swift 6.4 or later.

```bash
swift package resolve
swift package dump-package
swift build --build-tests -j 2
swift Tools/verify-product-scope.swift
swift Tools/verify-dependency-licenses.swift
git diff --check
```

Run the test bundles at the release or pull-request gate using the path
reported by `swift build --show-bin-path`.

```bash
python3 Tools/run-xctest-bundles.py --products-dir "$(swift build --show-bin-path)" \\
  ArchonCoreTests ArchonContextTests ArchonMemoryTests ArchonSearchTests
```

Package checks do not verify signed-app entitlements, live permissions or
physical-device behavior. See [consuming-app checks](../reference/consuming-app-handoff.md).
Historical results remain in [verification records](../verification/).
