"""Check release CLI interoperability, large indexes, and upstream gzip files."""

import argparse
import gzip
import hashlib
import os
from pathlib import Path
import random
import subprocess
import tempfile
import urllib.request
import zlib


def run(command, *args, ok=True):
    result = subprocess.run([*command, *map(str, args)], capture_output=True, timeout=180)
    assert (result.returncode == 0) == ok, (args, result.returncode, result.stderr)
    return result


def interoperability(native, js, directory):
    path = directory / "shared.gz"
    raw = bytes(range(256)) * 800
    path.write_bytes(gzip.compress(raw[:100000], compresslevel=0) + gzip.compress(raw[100000:]))
    for name, writer, reader in [("native", native, js), ("js", js, native)]:
        index = directory / (name + ".mgzi")
        run(writer, "build", path, 1, "--index", index)
        run(reader, "verify", path, "--index", index)
        assert run(reader, "read", path, 99998, 100, "--index", index, "--verify-on-load").stdout == raw[99998:100098]
    assert (directory / "native.mgzi").read_bytes() == (directory / "js.mgzi").read_bytes()


def check_diagnostics(native, js, directory):
    source = directory / "diagnostics.gz"
    source.write_bytes(gzip.compress(b"demo"))
    missing = directory / "absent.gz"
    out = directory / "existing.bin"
    out.write_bytes(b"original")
    cases = [
        ("build", missing),
        ("info", directory),
        ("read", source, 0, 1, "--require-index"),
        ("info", source, "--unknown"),
        ("read", source, "a", 1),
        ("read", source, 0, 1, "-o", out),
        ("verify", source, "--index", directory),
    ]
    if hasattr(os, "mkfifo"):
        pipe = directory / "unopened.fifo"
        os.mkfifo(pipe)
        cases.extend([("build", pipe), ("verify", source, "--index", pipe)])
    for command in (native, js):
        help_text = run(command, "--help").stdout.splitlines()
        assert help_text[0] == b"Usage:" and all(line.startswith(b"  gzindex ") for line in help_text[1:5])
        assert b"--verify-on-load" in help_text[2]
    for args in cases:
        errors = []
        for command in (native, js):
            result = subprocess.run([*command, *map(str, args)], capture_output=True, timeout=10)
            assert result.returncode == 1 and not result.stdout, (args, result)
            lines = result.stderr.splitlines()
            assert len(lines) == 1 and lines[0].startswith(b"gzindex: "), result.stderr
            assert b".mbt:" not in result.stderr and b"Failure:" not in result.stderr
            errors.append(lines[0])
        assert errors[0] == errors[1], errors
    assert out.read_bytes() == b"original"


def large_single_member(native, directory):
    path = directory / "large-single-member.gz"
    encoder = zlib.compressobj(1, wbits=31)
    chunk = b"Z" * (1 << 20)
    with path.open("wb") as output:
        for _ in range(4096):
            output.write(encoder.compress(chunk))
            output.write(encoder.flush(zlib.Z_SYNC_FLUSH))
        output.write(encoder.compress(b"end\0") + encoder.flush())
    sidecar = path.with_suffix(".gz.mgzi")
    result = run(native, "build", path, 1048576, ok=False)
    assert b"64 MiB" in result.stderr and not sidecar.exists()
    run(native, "build", path)
    assert 0 < sidecar.stat().st_size <= 64 * 1024 * 1024
    assert run(native, "verify", path).stdout == b"verified_bytes=4294967300\n"
    assert run(native, "read", path, 4294967294, 6, "--require-index").stdout == b"ZZend\0"
    print(f"Single gzip member: cross-4 GiB read passed, {sidecar.stat().st_size} index bytes")


def upstream(native, directory):
    manifest = Path(__file__).with_name("upstream_gzip.tsv")
    for line in manifest.read_text(encoding="utf-8").splitlines():
        digest, url = line.split()
        name = url.rsplit("/", 1)[-1]
        with urllib.request.urlopen(url, timeout=60) as response:
            compressed = response.read(16 * 1024 * 1024 + 1)
        assert hashlib.sha256(compressed).hexdigest() == digest, name
        raw = gzip.decompress(compressed)
        path = directory / name
        path.write_bytes(compressed)
        run(native, "build", path)
        assert run(native, "verify", path).stdout == f"verified_bytes={len(raw)}\n".encode()
        rng = random.Random(20261224)
        offsets = [0, len(raw) // 2, len(raw) - 32, len(raw)]
        offsets += [rng.randrange(len(raw)) for _ in range(12)]
        for offset in offsets:
            assert run(native, "read", path, offset, 4096, "--require-index").stdout == raw[offset:offset + 4096]
        print(f"{name}: {len(raw)} decoded bytes, {len(offsets)} ranges matched Python gzip")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("native", type=Path)
    parser.add_argument("--js", type=Path)
    parser.add_argument("--large", action="store_true")
    parser.add_argument("--upstream", action="store_true")
    args = parser.parse_args()
    if not (args.js or args.large or args.upstream):
        parser.error("choose at least one check")
    native = [str(args.native.resolve(strict=True))]
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        if args.js:
            js = ["node", str(args.js.resolve(strict=True))]
            check_diagnostics(native, js, directory)
            interoperability(native, js, directory)
            print("Native / JS sidecars matched in both directions")
        if args.large:
            large_single_member(native, directory)
        if args.upstream:
            upstream(native, directory)


if __name__ == "__main__":
    main()
