#!/usr/bin/env python3
import argparse
import os
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path


def run_bundle(products_dir: Path, bundle_name: str, timeout: int) -> tuple[str, int, bool]:
    bundle = products_dir / f"{bundle_name}.xctest"
    if not bundle.is_dir():
        print(f"[{bundle_name}] MISSING {bundle}", flush=True)
        return bundle_name, 127, False

    environment = os.environ.copy()
    if bundle_name in {"ArchonMemoryTests", "ArchonVisionTests"}:
        environment["SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH"] = "1"

    print(f"[{bundle_name}] START {bundle}", flush=True)
    process = subprocess.Popen(
        ["xcrun", "xctest", str(bundle)],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        bufsize=1,
        start_new_session=True,
        env=environment,
    )

    def pump_output() -> None:
        assert process.stdout is not None
        for line in process.stdout:
            sys.stdout.write(line)
            sys.stdout.flush()

    pump = threading.Thread(target=pump_output, daemon=True)
    pump.start()
    deadline = time.monotonic() + timeout
    timed_out = False
    while process.poll() is None:
        if time.monotonic() >= deadline:
            timed_out = True
            print(f"[{bundle_name}] TIMEOUT after {timeout}s; terminating process group", flush=True)
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            break
        time.sleep(0.2)

    status = process.wait()
    pump.join(timeout=5)
    if timed_out:
        print(f"[{bundle_name}] FAIL timeout", flush=True)
        return bundle_name, 124, True
    print(f"[{bundle_name}] EXIT {status}", flush=True)
    return bundle_name, status, False


def main() -> int:
    parser = argparse.ArgumentParser(description="Run SwiftPM XCTest bundles directly with per-bundle timeouts.")
    parser.add_argument("bundles", nargs="+", help="Bundle names without the .xctest extension")
    parser.add_argument("--products-dir", default=".build/out/Products/Debug")
    parser.add_argument("--timeout", type=int, default=600, help="Per-bundle timeout in seconds")
    args = parser.parse_args()

    products_dir = Path(args.products_dir)
    failures: list[tuple[str, int, bool]] = []
    started = time.monotonic()
    for bundle_name in args.bundles:
        result = run_bundle(products_dir, bundle_name, args.timeout)
        if result[1] != 0 or result[2]:
            failures.append(result)

    elapsed = time.monotonic() - started
    print(f"XCTEST_BUNDLES total={len(args.bundles)} failed={len(failures)} elapsed={elapsed:.1f}s", flush=True)
    for bundle_name, status, timed_out in failures:
        reason = "timeout" if timed_out else f"exit {status}"
        print(f"XCTEST_BUNDLE_FAILURE {bundle_name}: {reason}", flush=True)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
