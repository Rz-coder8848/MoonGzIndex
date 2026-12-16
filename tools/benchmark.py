"""Measure indexed and scan-then-read CLI paths on a deterministic stored gzip."""

import gzip
from pathlib import Path
import random
import statistics
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def main():
    subprocess.run(["moon", "build", "--release", "--target", "js"], cwd=ROOT, check=True)
    cli = ROOT / "_build/js/release/build/cmd/gzindex/gzindex.js"
    raw = random.Random(296).randbytes(8 * 1024 * 1024)

    def run(*args):
        start = time.perf_counter()
        result = subprocess.run(["node", str(cli), *map(str, args)], check=True, capture_output=True)
        return (time.perf_counter() - start) * 1000, result.stdout

    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "archive.gz"
        path.write_bytes(gzip.compress(raw, compresslevel=0))
        offset = len(raw) - 4096
        length = 2048
        scan = []
        indexed = []
        for _ in range(5):
            elapsed, actual = run("read", path, offset, length)
            assert actual == raw[offset : offset + length]
            scan.append(elapsed)
        build, _ = run("build", path)
        for _ in range(5):
            elapsed, actual = run("read", path, offset, length)
            assert actual == raw[offset : offset + length]
            indexed.append(elapsed)
        print(f"gzip_bytes={path.stat().st_size}")
        print(f"sidecar_bytes={Path(str(path) + '.mgzi').stat().st_size}")
        print(f"build_ms={build:.1f}")
        print(f"scan_then_read_median_ms={statistics.median(scan):.1f}")
        print(f"indexed_read_median_ms={statistics.median(indexed):.1f}")


if __name__ == "__main__":
    main()
