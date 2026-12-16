"""Compare the released CLI against Python gzip on a seeded gzip corpus."""

import argparse
import gzip
import json
import random
import subprocess
import tempfile
import zlib
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PROFILES = [
    ("stored", 0, zlib.Z_DEFAULT_STRATEGY),
    ("fast", 1, zlib.Z_DEFAULT_STRATEGY),
    ("maximum", 9, zlib.Z_DEFAULT_STRATEGY),
    ("fixed", 6, zlib.Z_FIXED),
    ("huffman", 6, zlib.Z_HUFFMAN_ONLY),
    ("rle", 6, zlib.Z_RLE),
]


def member(raw, level, strategy, rng):
    encoder = zlib.compressobj(level, zlib.DEFLATED, 31, 8, strategy)
    compressed = []
    position = 0
    while position < len(raw):
        stop = min(position + rng.choice((17, 257, 8191, 32768)), len(raw))
        compressed.append(encoder.compress(raw[position:stop]))
        position = stop
        if position < len(raw) and rng.randrange(3) == 0:
            compressed.append(encoder.flush(rng.choice((zlib.Z_BLOCK, zlib.Z_SYNC_FLUSH))))
    compressed.append(encoder.flush())
    return b"".join(compressed)


def cases(seed):
    rng = random.Random(seed)
    mixtures = [
        ("empty", [b""]),
        ("short", [b"a", b"", b"\x00\xff", bytes(range(256))]),
        ("repeated", [b"record: aaaabbbbcccc\n" * 2500, b"", b"x" * 33011]),
        ("mixed", [rng.getrandbits(8 * 65537).to_bytes(65537, "little"), bytes(range(256)) * 129, b""]),
    ]
    for label, members in mixtures:
        for profile, level, strategy in PROFILES:
            compressed = b"".join(member(raw, level, strategy, rng) for raw in members)
            expected = b"".join(members)
            assert gzip.decompress(compressed) == expected
            boundary = len(members[0])
            n = len(expected)
            ranges = [
                (0, 0),
                (0, 7),
                (max(0, boundary - 1), 4),
                (n, 32),
                (max(0, n - 1), 64),
                (n // 2, rng.randrange(1, 8193)),
                (rng.randrange(n + 1), rng.randrange(1, 4097)),
                (max(0, n - 32), 9223372036854775807),
            ]
            yield f"{label}-{profile}", compressed, expected, ranges


class Runner:
    def __init__(self, cli):
        self.cli = cli
        self.last = None

    def run(self, *args, failed=False):
        self.last = {"args": list(map(str, args))}
        result = subprocess.run(
            ["node", str(self.cli), *map(str, args)],
            cwd=ROOT,
            capture_output=True,
            timeout=30,
        )
        self.last = {
            "args": list(map(str, args)),
            "returncode": result.returncode,
            "stderr": result.stderr.decode("utf-8", errors="replace"),
            "stdout_length": len(result.stdout),
        }
        if failed:
            assert result.returncode != 0 and not result.stdout and result.stderr, self.last
        else:
            assert result.returncode == 0, self.last
        return result.stdout


def check_case(runner, path, expected, ranges, interval):
    runner.run("build", path, interval)
    assert runner.run("verify", path) == f"verified_bytes={len(expected)}\n".encode()
    stats = json.loads(runner.run("info", path, "--json"))
    assert int(stats["uncompressed_bytes"]) == len(expected), stats
    for offset, length in ranges:
        actual = runner.run("read", path, offset, length)
        assert actual == expected[offset : offset + length], (offset, length, runner.last)
    runner.run("read", path, len(expected) + 1, 1, failed=True)


def check_invalid(runner, directory):
    valid = gzip.compress(b"standalone member", mtime=0)
    bad_crc = valid[:-8] + bytes([valid[-8] ^ 1]) + valid[-7:]
    bad_isize = valid[:-4] + bytes([valid[-4] ^ 1]) + valid[-3:]
    bad_header = valid[:3] + bytes([valid[3] | 0x20]) + valid[4:]
    fixtures = {
        "short-header": valid[:9],
        "short-trailer": valid[:-1],
        "wrong-crc": bad_crc,
        "wrong-isize": bad_isize,
        "reserved-header-flag": bad_header,
        "incomplete-next-member": valid + valid[:6],
    }
    for name, content in fixtures.items():
        path = directory / (name + ".gz")
        path.write_bytes(content)
        try:
            gzip.decompress(content)
        except (EOFError, OSError, zlib.error):
            pass
        else:
            # Python accepts some reserved header flags. RFC 1952 requires
            # reserved bits to be zero, a separate strictness requirement.
            assert name == "reserved-header-flag"
        runner.run("verify", path, failed=True)
    return len(fixtures)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=int, default=20261216)
    parser.add_argument("--cli", type=Path, help="path to an already compiled gzindex.js")
    parser.add_argument("--artifacts", type=Path, help="preserve a failing case in this directory")
    args = parser.parse_args()

    if args.cli is None:
        subprocess.run(["moon", "build", "--release", "--target", "js"], cwd=ROOT, check=True)
        cli = ROOT / "_build/js/release/build/cmd/gzindex/gzindex.js"
    else:
        cli = args.cli.resolve()
    runner = Runner(cli)
    fixture_count = read_count = 0
    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        for label, compressed, expected, ranges in cases(args.seed):
            interval = (1, 4096, 1048576)[fixture_count % 3]
            path = directory / (label + ".gz")
            path.write_bytes(compressed)
            try:
                check_case(runner, path, expected, ranges, interval)
            except (AssertionError, ValueError, subprocess.TimeoutExpired) as error:
                report = {
                    "seed": args.seed, "case": label, "interval": interval,
                    "last_command": runner.last, "error": str(error),
                }
                if args.artifacts:
                    out = args.artifacts.resolve() / label
                    out.mkdir(parents=True, exist_ok=True)
                    (out / "input.gz").write_bytes(compressed)
                    sidecar = Path(str(path) + ".mgzi")
                    if sidecar.is_file():
                        (out / "input.gz.mgzi").write_bytes(sidecar.read_bytes())
                    (out / "failure.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
                raise AssertionError(json.dumps(report, indent=2)) from error
            fixture_count += 1
            read_count += len(ranges)
        invalid = check_invalid(runner, directory)
    print(f"seed={args.seed}, gzip_files={fixture_count}, matched_ranges={read_count}, invalid_files={invalid}")


if __name__ == "__main__":
    main()
