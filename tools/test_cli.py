"""Compare independent gzip streams and exact CLI bytes across processes."""

import argparse
import gzip
import json
from pathlib import Path
import random
import struct
import subprocess
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]


CLI = ['moon', 'run', '--target', 'js', 'cmd/gzindex', '--']


def invoke(*args):
    return subprocess.run(
        [*CLI, *map(str, args)],
        cwd=ROOT, capture_output=True, check=False,
    )


def run(*args, success=True):
    result = invoke(*args)
    if success:
        assert result.returncode == 0, result.stderr
    else:
        assert result.returncode != 0 and not result.stdout and result.stderr
    return result.stdout


def mixed_blocks():
    # First fixed block ends at bit 18 after emitting A. The second fixed block
    # copies A three times. The following stored header ends at bit 43, so
    # restart at bit 18 must preserve the original byte-alignment phase.
    bits = "010011100010000000" + "0100000001000000000000" + "100"
    raw = bytes(
        sum(int(bit) << index for index, bit in enumerate(bits[i : i + 8]))
        for i in range(0, len(bits), 8)
    )
    plain = b"AAAAXYZ"
    raw += struct.pack("<HH", 3, 65532) + b"XYZ"
    member = bytes.fromhex("1f8b08000000000000ff") + raw
    member += struct.pack("<II", zlib.crc32(plain), len(plain))
    assert gzip.decompress(member) == plain
    return member


def full_window(tag=b"XYZ"):
    # Stored bytes prime the full 32 KiB window. The final fixed block
    # copies three bytes from distance 32,768 at a saved checkpoint.
    history = tag + b"\0" * 32765
    raw = b"\0" + struct.pack("<HH", 32768, 32767) + history
    bits = "110" + "0000001" + "11101" + "1" * 13 + "0000000"
    raw += bytes(
        sum(int(bit) << index for index, bit in enumerate(bits[i : i + 8]))
        for i in range(0, len(bits), 8)
    )
    plain = history + tag
    header = bytes.fromhex("1f8b081e0000000000ff")
    header += struct.pack("<H", 4) + b"test" + b"name\0comment\0"
    header += struct.pack("<H", zlib.crc32(header) & 0xffff)
    member = header + raw + struct.pack("<II", zlib.crc32(plain), len(plain))
    assert gzip.decompress(member) == plain
    return member


def expected_stats(source, sidecar):
    compressed, uncompressed, _, count = struct.unpack_from("<QQII", sidecar, 8)
    offset = 32
    spans = []
    history = previous = 0
    for _ in range(count):
        _, position, _, width = struct.unpack_from("<QQII", sidecar, offset)
        spans.append(position - previous)
        previous = position
        offset += 24 + width
        history += width
    spans.append(uncompressed - previous)
    assert compressed == len(source) and offset + 4 == len(sidecar)
    return {
        "compressed_bytes": str(compressed),
        "uncompressed_bytes": str(uncompressed),
        "checkpoints": count,
        "history_bytes": history,
        "sidecar_bytes": len(sidecar),
        "max_checkpoint_span_bytes": str(max(spans)),
    }


def check_checkpoint_tradeoff(directory):
    path = directory / "spacing.gz"
    plain = bytes(range(256)) * 800
    compressed = gzip.compress(plain, compresslevel=0)
    path.write_bytes(compressed)
    sidecar = Path(str(path) + ".mgzi")
    sparse = json.loads(run("info", path, "--json"))
    assert not sidecar.exists()

    run("build", path)
    sparse_expected = expected_stats(compressed, sidecar.read_bytes())
    assert sparse == sparse_expected
    run("build", path, 1)
    dense = json.loads(run("info", path, "--json"))
    assert dense == expected_stats(compressed, sidecar.read_bytes())
    assert dense["checkpoints"] > sparse["checkpoints"]
    assert dense["sidecar_bytes"] > sparse["sidecar_bytes"]
    assert int(dense["max_checkpoint_span_bytes"]) < int(sparse["max_checkpoint_span_bytes"])
    assert run("read", path, 183000, 31) == plain[183000:183031]


def check_ranges(path, compressed, offsets, interval):
    path.write_bytes(compressed)
    expected = gzip.decompress(compressed)
    run("build", path, interval)
    sidecar = Path(str(path) + ".mgzi")
    assert sidecar.read_bytes().startswith(b"MGZI\x01")
    assert json.loads(run("info", path, "--json")) == expected_stats(compressed, sidecar.read_bytes())
    info = run("info", path)
    assert f"uncompressed_bytes={len(expected)}".encode() in info
    assert int(info.split(b"checkpoints=")[1]) > 1
    assert run("verify", path) == f"verified_bytes={len(expected)}\n".encode()
    for offset, length in offsets:
        assert run("read", path, offset, length) == expected[offset : offset + length]
    run("read", path, len(expected) + 1, 1, success=False)
    return sidecar


def check_zero_padding(directory):
    first = b"first member\n"
    last = b"\x00\xfflast member\n"
    padding = bytes(65537)  # Span more than one positioned read cache.
    empty = gzip.compress(b"", mtime=0)
    compressed = gzip.compress(first, mtime=0) + padding + empty + b"\0"
    compressed += gzip.compress(last, mtime=0) + padding
    path = directory / "padded.gz"
    path.write_bytes(compressed)
    size = len(first + last)
    assert run("verify", path, "--max-output", size) == f"verified_bytes={size}\n".encode()
    saved = check_ranges(path, compressed, [(len(first) - 3, 8), (len(first), 4)], 1)
    before = saved.read_bytes()
    path.write_bytes(compressed + b"\x7f")
    run("build", path, success=False)
    assert saved.read_bytes() == before

    invalid = directory / "not-padding.gz"
    corrupt_empty = empty[:-8] + b"\x01" + empty[-7:]
    for payload in (
        padding, b"\0" + compressed, compressed + b"\x7f",
        compressed + b"\x1f", corrupt_empty + padding,
    ):
        invalid.write_bytes(payload)
        run("verify", invalid, success=False)

    empty_path = directory / "padded-empty.gz"
    empty_path.write_bytes(empty + padding)
    run("build", empty_path, "--max-output", 0)
    assert run("verify", empty_path) == b"verified_bytes=0\n"
    assert run("read", empty_path, 0, 1) == b""


def verify_stale_history(directory):
    # The second member changes at byte 60,000 and gets its own valid trailer.
    # Neither change lies in the head, middle or tail sampled by MGZI v1.
    plain = b"A" * 80000
    member = gzip.compress(plain, compresslevel=0)
    changed = gzip.compress(plain[:60000] + b"B" + plain[60001:], compresslevel=0)
    original = member * 5
    replacement = member + changed + member * 3
    tail = len(original) - 4096
    assert len(original) == len(replacement)
    for offset in (0, tail // 2, tail):
        assert original[offset : offset + 4096] == replacement[offset : offset + 4096]
    assert gzip.decompress(replacement) != gzip.decompress(original)

    path = directory / "stale.gz"
    path.write_bytes(original)
    assert run("verify", path) == b"verified_bytes=400000\n"
    run("build", path, 1)
    sidecar = Path(str(path) + ".mgzi")
    initial_index = sidecar.read_bytes()
    assert run("verify", path) == b"verified_bytes=400000\n"

    path.write_bytes(replacement)
    assert b"uncompressed_bytes=400000" in run("info", path)
    run("verify", path, success=False)
    assert sidecar.read_bytes() == initial_index
    run("build", path, 1)
    assert run("verify", path) == b"verified_bytes=400000\n"


def check_verified_queries(directory):
    # The last block copies the changed bytes from the saved 32 KiB history.
    member = full_window()
    original = member * 5
    replacement = member + full_window(b"ABC") + member * 3
    offset = 32771 + 32768
    expected = gzip.decompress(replacement)[offset:offset + 3]
    assert expected == b"ABC"
    source = directory / "history.gz"
    source.write_bytes(original)
    run("build", source, 1)
    source.write_bytes(replacement)
    assert run("read", source, offset, 3) == b"XYZ"  # v1 sampling blind spot
    target = directory / "stale.bin"
    query = ("read", source, offset, 3, "--verify-on-load")
    for args in (query, (*query, "-o", target), ("info", source, "--json", "--verify-on-load")):
        result = invoke(*args)
        assert result.returncode == 1 and not result.stdout and b"Rebuild" in result.stderr
    assert not target.exists()
    run("build", source, 1)
    assert run(*query, "--require-index", "--max-output", 163855) == expected
    run(*query, "--max-output", 163854, success=False)
    assert run("info", source, "--verify-on-load").startswith(b"uncompressed_bytes=163855")
    run("build", source, "--verify-on-load", success=False)
    run("verify", source, "--verify-on-load", success=False)
    run(*query, "--verify-on-load", success=False)
    custom = directory / "strict.mgzi"
    Path(str(source) + ".mgzi").rename(custom)
    assert run(*query, "--index", custom) == expected
    run(*query, "--require-index", success=False)
    assert run(*query) == expected
    run(*query, "--max-output", 20, success=False)


def check_output_files(directory):
    source = directory / "export.gz"
    plain = bytes(range(256)) * 1000
    compressed = gzip.compress(plain)
    source.write_bytes(compressed)
    run("build", source)
    destination = directory / "slice with spaces.bin"

    assert run("read", source, 17, 150000, "-o", destination) == b""
    expected = plain[17:150017]
    assert destination.read_bytes() == expected
    run("read", source, 0, 1, "--output", destination, success=False)
    assert destination.read_bytes() == expected
    run("read", source, 0, 1, "-o", source, success=False)
    assert source.read_bytes() == compressed

    empty = directory / "empty.bin"
    run("read", source, len(plain), 8, "--output", empty)
    assert empty.read_bytes() == b""
    absent = directory / "absent.bin"
    run("read", source, len(plain) + 1, 1, "-o", absent, success=False)
    assert not absent.exists()
    assert not list(directory.glob(".gzindex-range-*"))
    assert not list(directory.glob("*.gzindex-*.tmp"))


def check_partial_decode_cleanup(directory):
    # Damage a stored block beyond the first output chunk in member two.
    # The damaged byte lies outside all regions sampled when loading MGZI v1.
    plain = b"X" * 220000
    member = gzip.compress(plain, compresslevel=0)
    source = directory / "partial.gz"
    original = member * 5
    source.write_bytes(original)
    run("build", source)

    block = 10
    scanned = 0
    while scanned < 65536:
        assert member[block] & 7 == 0
        length = struct.unpack_from("<H", member, block + 1)[0]
        scanned += length
        block += 5 + length
    broken = bytearray(original)
    broken[len(member) + block + 3] ^= 1
    source.write_bytes(broken)
    partial = invoke("read", source, len(plain), len(plain))
    assert partial.returncode != 0 and len(partial.stdout) >= 65536
    assert partial.stdout == plain[:len(partial.stdout)]

    destination = directory / "incomplete.bin"
    run("read", source, len(plain), len(plain), "-o", destination, success=False)
    assert not destination.exists()
    assert not list(directory.glob(".gzindex-range-*"))
    assert not list(directory.glob("*.gzindex-*.tmp"))


def check_scan_limits(directory):
    source = directory / "limited.gz"
    first = gzip.compress(b"abcd", mtime=0)
    second = gzip.compress(b"efghi", mtime=0)
    original = first + gzip.compress(b"", mtime=0) + second
    source.write_bytes(original)
    sidecar = Path(str(source) + ".mgzi")
    result = invoke("build", source, "--max-output", 8)
    assert result.returncode != 0 and b"8-byte scan limit" in result.stderr
    assert not result.stdout and not sidecar.exists()
    run("verify", source, "--max-output", 8, success=False)
    assert run("verify", source, "--max-output", 9) == b"verified_bytes=9\n"
    run("build", source, 1, "--max-output", 9)
    saved = sidecar.read_bytes()
    run("build", source, "--max-output", 8, success=False)
    run("verify", source, "--max-output", 8, success=False)
    assert sidecar.read_bytes() == saved
    assert run("verify", source, "--max-output", 9) == b"verified_bytes=9\n"

    # The exact budget still requires a valid CRC trailer.
    invalid = directory / "bad-limited.gz"
    invalid.write_bytes(first[:-8] + bytes([first[-8] ^ 1]) + first[-7:])
    result = invoke("verify", invalid, "--max-output", 4)
    assert result.returncode != 0 and b"InvalidTrailer" in result.stderr


def check_query_scan_policy(directory):
    source = directory / "query-policy.gz"
    plain = bytes(range(128)) * 10
    source.write_bytes(gzip.compress(plain, mtime=0))
    sidecar = Path(str(source) + ".mgzi")
    out = directory / "query.out"

    for args in (
        ("read", source, 8, 3, "-o", out, "--require-index"),
        ("info", source, "--require-index", "--json"),
    ):
        result = invoke(*args)
        assert result.returncode != 0 and b"required sidecar is missing" in result.stderr
        assert not result.stdout
    for args in (
        ("read", source, 8, 3, "--max-output", len(plain) - 1, "-o", out),
        ("info", source, "--json", "--max-output", len(plain) - 1),
    ):
        result = invoke(*args)
        assert result.returncode != 0 and b"scan limit" in result.stderr
        assert not result.stdout
    assert not out.exists() and not sidecar.exists()

    assert run("read", source, 8, 3, "--max-output", len(plain)) == plain[8:11]
    temporary = json.loads(run("info", source, "--max-output", len(plain), "--json"))
    assert temporary["uncompressed_bytes"] == str(len(plain))
    assert not sidecar.exists()

    run("build", source)
    saved = sidecar.read_bytes()
    assert run("read", source, 8, 3, "--require-index", "--max-output", 0, "-o", out) == b""
    assert out.read_bytes() == plain[8:11]
    from_sidecar = json.loads(run("info", source, "--max-output", 0, "--json", "--require-index"))
    assert from_sidecar == temporary and saved == sidecar.read_bytes()

    run("info", source, "--require-index", "--require-index", success=False)
    run("read", source, 0, 1, "--max-output", success=False)
    run("read", source, 0, 1, "--json", success=False)
    run("info", source, "-o", out, success=False)

    sidecar.write_bytes(saved[:-1])
    run("read", source, 0, 1, "--require-index", success=False)
    run("info", source, "--max-output", len(plain), success=False)
    assert sidecar.read_bytes() == saved[:-1]


def check_custom_sidecar(directory):
    source_dir = directory / "source"
    index_dir = directory / "another directory"
    source_dir.mkdir()
    index_dir.mkdir()
    source = source_dir / "sample.gz"
    plain = bytes(range(256)) * 310
    compressed = gzip.compress(plain, compresslevel=0)
    source.write_bytes(compressed)
    adjacent = Path(str(source) + ".mgzi")
    chosen = index_dir / "external.mgzi"
    output = index_dir / "slice.bin"

    run("build", source, 1, "--index", chosen, "--max-output", len(plain))
    assert chosen.exists() and not adjacent.exists()
    saved = chosen.read_bytes()
    run("build", source, "--index", chosen, success=False)
    run("build", source, "--index", source, success=False)
    assert chosen.read_bytes() == saved and source.read_bytes() == compressed
    assert not list(index_dir.glob(".gzindex-range-*"))

    # An explicitly selected index takes precedence over the colocated path.
    adjacent.write_bytes(b"unrelated")
    assert run("verify", source, "--index", chosen) == f"verified_bytes={len(plain)}\n".encode()
    stats = json.loads(run("info", source, "--json", "--index", chosen))
    assert stats == expected_stats(compressed, saved)
    run("read", source, 30000, 551, "--index", chosen, "-o", output)
    assert output.read_bytes() == plain[30000:30551]
    assert adjacent.read_bytes() == b"unrelated"
    adjacent.write_bytes(saved)
    assert run("read", source, 30000, 551) == plain[30000:30551]

    missing = index_dir / "missing.mgzi"
    for arguments in (("read", source, 0, 1), ("info", source), ("verify", source)):
        run(*arguments, "--index", missing, success=False)
    run("info", source, "--index", chosen, "--index", chosen, success=False)
    assert not missing.exists()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--native', type=Path)
    args = parser.parse_args()
    if args.native:
        CLI[:] = [str(args.native.resolve())]
    random_gen = random.Random(781)
    first = bytes(range(256)) * 1200
    second = b"\x00\xffsecond member\n"
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "sample with spaces 数据.gz"
        compressed = gzip.compress(first) + gzip.compress(b"") + gzip.compress(second)
        sidecar = check_ranges(
            path, compressed,
            [(65535, 15), (len(first) - 2, 10), (len(first), 100),
             (len(first) + len(second), 1), (0, (1 << 63) - 1)],
            1024,
        )
        saved = sidecar.read_bytes()
        path.write_bytes(compressed[:-1])
        run("read", path, 0, 1, success=False)
        run("build", path, success=False)
        assert sidecar.read_bytes() == saved
        path.write_bytes(compressed)
        sidecar.write_bytes(saved[:-1])
        run("read", path, 0, 1, success=False)

        path = Path(tmp) / "mixed.gz"
        check_ranges(path, mixed_blocks(), [(1, 6), (4, 3), (0, 7)], 1)

        path = Path(tmp) / "window.gz"
        window = full_window()
        check_ranges(path, window, [(32768, 3), (32767, 4)], 1)
        invalid_header = bytearray(window)
        invalid_header[10 + 2 + 4 + len(b"name\0comment\0")] ^= 1
        path.write_bytes(invalid_header)
        run("verify", path, success=False)

        path = Path(tmp) / "dynamic.gz"
        chunks = [
            (b"alpha beta gamma delta " * 3000) + bytes(random_gen.randrange(256) for _ in range(9000))
            for _ in range(6)
        ]
        encoder = zlib.compressobj(level=6, wbits=31)
        data = b"".join(encoder.compress(chunk) + encoder.flush(zlib.Z_BLOCK) for chunk in chunks)
        data += encoder.flush()
        total = sum(map(len, chunks))
        ranges = [(random_gen.randrange(total), random_gen.randrange(1, 2049)) for _ in range(8)]
        check_ranges(path, data, ranges, 16384)
        verify_stale_history(Path(tmp))
        check_verified_queries(Path(tmp))
        check_output_files(Path(tmp))
        check_partial_decode_cleanup(Path(tmp))
        check_checkpoint_tradeoff(Path(tmp))
        check_scan_limits(Path(tmp))
        check_zero_padding(Path(tmp))
        check_query_scan_policy(Path(tmp))
        check_custom_sidecar(Path(tmp))
    print("CLI range, block alignment, sidecar reuse and invalid-input checks passed.")


if __name__ == "__main__":
    main()
