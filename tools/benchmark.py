"""Compare gzip build and indexed range times on deterministic fixtures."""

import argparse
import gzip
from pathlib import Path
import random
import statistics
import subprocess
import tempfile
import time
import zlib

ROOT = Path(__file__).resolve().parents[1]
SIZE = 8 * 1024 * 1024


def dynamic_fixture():
    rng = random.Random(781)
    phrase = b"server=app status=ok event=archive record="
    chunk = b"".join(phrase + rng.randbytes(23).hex().encode() + b"\n" for _ in range(15000))
    encoder = zlib.compressobj(level=6, wbits=31)
    compressed = []
    for _ in range(6):
        compressed.append(encoder.compress(chunk))
        compressed.append(encoder.flush(zlib.Z_BLOCK))
    compressed.append(encoder.flush())
    stream = b"".join(compressed)
    raw = chunk * 6
    assert (stream[10] >> 1) & 3 == 2
    assert gzip.decompress(stream) == raw
    return raw, stream


def run(cli, *args):
    start = time.perf_counter()
    result = subprocess.run(
        ["node", str(cli), *map(str, args)], check=True, capture_output=True
    )
    return (time.perf_counter() - start) * 1000, result.stdout


def benchmark(directory, dataset, raw, stream, variants, repeat):
    path = directory / (dataset + ".gz")
    path.write_bytes(stream)
    offset = len(raw) - 4096
    length = 2048
    results = {name: {"build": [], "read": []} for name, _ in variants}
    sidecar = Path(str(path) + ".mgzi")
    reference_sidecar = None
    for _ in range(repeat):
        for name, cli in variants:
            elapsed, _ = run(cli, "build", path)
            results[name]["build"].append(elapsed)
            encoded_index = sidecar.read_bytes()
            if reference_sidecar is None:
                reference_sidecar = encoded_index
            assert encoded_index == reference_sidecar
            elapsed, output = run(cli, "read", path, offset, length)
            assert output == raw[offset : offset + length]
            results[name]["read"].append(elapsed)
    print(f"{dataset}: source={len(raw)}, gzip={len(stream)}, sidecar={sidecar.stat().st_size}")
    for name, timings in results.items():
        build = statistics.median(timings["build"])
        read = statistics.median(timings["read"])
        print(f"  {name}: build_median_ms={build:.1f}, indexed_read_median_ms={read:.1f}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, help="compiled CLI JavaScript from an earlier revision")
    parser.add_argument("--repeat", type=int, default=5)
    args = parser.parse_args()
    if args.repeat < 1:
        parser.error("--repeat must be positive")
    subprocess.run(["moon", "build", "--release", "--target", "js"], cwd=ROOT, check=True)
    cli = ROOT / "_build/js/release/build/cmd/gzindex/gzindex.js"
    variants = [("current", cli)]
    if args.baseline:
        variants.insert(0, ("baseline", args.baseline.resolve()))

    raw = random.Random(296).randbytes(SIZE)
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        benchmark(directory, "stored", raw, gzip.compress(raw, compresslevel=0), variants, args.repeat)
        data, stream = dynamic_fixture()
        benchmark(directory, "dynamic", data, stream, variants, args.repeat)


if __name__ == "__main__":
    main()
