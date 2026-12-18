"""Compare one-shot native CLI operations against indexed_gzip subprocesses."""

import argparse
import gzip
import platform
import random
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import indexed_gzip

from benchmark import SIZE, dynamic_fixture

WORKER = """
import sys
import indexed_gzip
op, source, index, *args = sys.argv[1:]
if op == "build":
    with indexed_gzip.IndexedGzipFile(source, spacing=1048576) as file:
        file.build_full_index()
        file.export_index(index)
else:
    with indexed_gzip.IndexedGzipFile(source, index_file=index) as file:
        file.seek(int(args[0]))
        sys.stdout.buffer.write(file.read(int(args[1])))
"""


def measure(command):
    start = time.perf_counter()
    result = subprocess.run(list(map(str, command)), capture_output=True, check=True)
    return (time.perf_counter() - start) * 1000, result.stdout


def compare(root, name, raw, compressed, native, repeat):
    source = root / (name + ".gz")
    source.write_bytes(compressed)
    native_index = root / (name + ".mgzi")
    python_index = root / (name + ".gzidx")
    worker = [sys.executable, "-c", WORKER]
    builds = [
        [native, "build", source, 1048576, "--index", native_index],
        [*worker, "build", source, python_index],
    ]
    readers = [
        [native, "read", source],
        [*worker, "read", source, python_index],
    ]
    rng = random.Random(20261218)
    offsets = [rng.randrange(len(raw) - 2048) for _ in range(12)]
    build_ms = [[], []]
    read_ms = [[], []]
    for trial in range(repeat):
        order = [trial % 2, (trial + 1) % 2]
        for variant in order:
            (native_index, python_index)[variant].unlink(missing_ok=True)
            elapsed, _ = measure(builds[variant])
            build_ms[variant].append(elapsed)
        for offset in offsets:
            for variant in order:
                suffix = ["--index", native_index] if variant == 0 else []
                elapsed, result = measure([*readers[variant], offset, 2048, *suffix])
                assert result == raw[offset : offset + 2048], (name, variant, offset)
                read_ms[variant].append(elapsed)
    print(f"{name}: uncompressed={len(raw)}, gzip={len(compressed)}")
    for i, (label, index) in enumerate(
        [("MoonGzIndex", native_index), ("indexed_gzip", python_index)]
    ):
        print(f"  {label}: index_bytes={index.stat().st_size}, "
              f"build_ms={statistics.median(build_ms[i]):.2f}, "
              f"read_ms={statistics.median(read_ms[i]):.2f}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("native", type=Path)
    parser.add_argument("--repeat", type=int, default=5)
    args = parser.parse_args()
    if args.repeat < 1:
        parser.error("--repeat must be positive")
    print(platform.platform(), platform.machine(), "Python", platform.python_version(),
          "indexed_gzip", indexed_gzip.__version__)
    print(f"{args.repeat} builds and {args.repeat * 12} one-shot reads per tool per fixture")
    native = args.native.resolve(strict=True)
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        raw = random.Random(296).randbytes(SIZE)
        compare(root, "stored", raw, gzip.compress(raw, compresslevel=0, mtime=0), native, args.repeat)
        raw, compressed = dynamic_fixture()
        compare(root, "dynamic", raw, compressed, native, args.repeat)


if __name__ == "__main__":
    main()
