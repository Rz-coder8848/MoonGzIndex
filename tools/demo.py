"""Run the offline MoonGzIndex acceptance demo and check each result."""

import argparse
import gzip
import io
import json
from pathlib import Path
import struct
import subprocess
import sys
import tarfile
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
LOG_RECORD = b"WARN queue lag exceeded 500 ms\n"


class DemoFailure(Exception):
    pass


def require(condition, label):
    if not condition:
        raise DemoFailure(label)


def stored_gzip(blocks):
    """Encode one gzip member with fixed, byte-aligned DEFLATE blocks."""
    result = bytearray(b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\xff")
    for index, block in enumerate(blocks):
        length = len(block)
        result.extend(struct.pack("<BHH", int(index == len(blocks) - 1),
                                  length, length ^ 0xffff))
        result.extend(block)
    plain = b"".join(blocks)
    result.extend(struct.pack("<II", zlib.crc32(plain), len(plain)))
    return bytes(result)


def log_excerpt(run, folder):
    print("[1/4] Single-member log")
    block = b"INFO archive replayed historical record\n" * 1000
    source = folder / "operations.log.gz"
    source.write_bytes(stored_gzip([block] * 10 + [LOG_RECORD]))
    offset = len(block) * 10
    plain = gzip.decompress(source.read_bytes())
    require(plain[offset:] == LOG_RECORD, "log fixture")
    run("build", source.name, 4096)
    stats = json.loads(run("info", source.name, "--require-index", "--json"))
    require(stats["checkpoints"] > 1, "multiple log checkpoints")
    require(int(stats["uncompressed_bytes"]) == len(plain), "log original size")
    require(int(stats["compressed_bytes"]) == source.stat().st_size, "log gzip size")
    sidecar = folder / (source.name + ".mgzi")
    require(stats["sidecar_bytes"] == sidecar.stat().st_size, "log index size")
    actual = run("read", source.name, offset, len(LOG_RECORD), "--require-index", "--verify-on-load")
    require(actual == plain[offset:], "log byte comparison")
    verified = run("verify", source.name).splitlines()
    require(verified == [f"verified_bytes={len(plain)}".encode()], "full log verification")
    print("  Original={uncompressed_bytes} gzip={compressed_bytes} "
          "checkpoints={checkpoints} index={sidecar_bytes}".format(**stats))
    print(f"  Offset={offset} length={len(actual)}")
    print("  " + actual.decode("ascii").rstrip("\n"))
    print("  Index reuse, bytes and full verification: PASS")


def archive_preview(run, folder):
    print("[3/4] Binary archive")
    contents = bytes(range(256)) * 1024
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w", format=tarfile.USTAR_FORMAT) as archive:
        entry = tarfile.TarInfo("preview.bin")
        entry.size = len(contents)
        archive.addfile(entry, io.BytesIO(contents))
    archive_path = folder / "binary.tar.gz"
    archive_path.write_bytes(gzip.compress(buffer.getvalue(), mtime=0))
    with tarfile.open(archive_path, "r:gz") as reference:
        payload_offset = reference.getmember("preview.bin").offset_data
        expected = reference.extractfile("preview.bin").read()[197123:197187]

    (folder / "external index").mkdir()
    sidecar = "external index/archive.mgzi"
    run("build", archive_path.name, "--index", sidecar)
    run("read", archive_path.name, payload_offset + 197123, 64,
        "--index", sidecar, "-o", "preview.bin")
    actual = (folder / "preview.bin").read_bytes()
    require(len(actual) == 64 and actual == expected, "archive byte comparison")
    require((folder / sidecar).is_file(), "external index exists")
    require(not (folder / (archive_path.name + ".mgzi")).exists(), "no adjacent index")
    print(f"  Payload offset=197123 length={len(actual)}")
    print(f"  First 16 bytes={actual[:16].hex(' ')}")
    print("  External index and exported bytes: PASS")


def error_recovery(run, folder):
    print("[4/4] Errors and recovery")
    source = folder / "recovery.gz"
    sidecar = folder / "recovery.gz.mgzi"
    output = folder / "kept.bin"
    following = b"updated record\n"
    source.write_bytes(stored_gzip([b"original record\n"]))

    def reject(label, diagnostic, *args):
        run(*args, failure=(label, diagnostic))
        print(f"  {label}: PASS")

    args = ("read", source.name, 0, 4, "--require-index")
    reject("Missing index", b"required sidecar is missing", *args)
    run("build", source.name)
    valid_sidecar = sidecar.read_bytes()
    sidecar.write_bytes(b"invalid")
    reject("Corrupt index", b"sidecar is invalid", *args)
    sidecar.write_bytes(valid_sidecar)
    source.write_bytes(stored_gzip([following]))
    reject("Changed source", b"different gzip file", *args)
    run("build", source.name)
    require(run(*args) == gzip.decompress(source.read_bytes())[:4], "rebuilt index")
    print("  Rebuild and retry: PASS")

    reject("Past EOF", b"OffsetPastEnd", "read", source.name, 100, 1)
    output.write_bytes(b"keep me")
    run("read", source.name, 0, 4, "-o", output.name,
        failure=("Existing output", b"unable to save the requested range"))
    require(output.read_bytes() == b"keep me", "existing output preserved")
    print("  Existing output preserved: PASS")

    valid_sidecar = sidecar.read_bytes()
    run("build", source.name, "--max-output", 1,
        failure=("Scan limit", b"scan limit"))
    require(sidecar.read_bytes() == valid_sidecar, "existing index preserved")
    print("  Scan limit preserves index: PASS")

    broken = bytearray(source.read_bytes())
    broken[-8] ^= 1
    (folder / "bad-crc.gz").write_bytes(broken)
    reject("Trailer CRC rejected", b"InvalidTrailer", "verify", "bad-crc.gz")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    target = parser.add_mutually_exclusive_group()
    target.add_argument("--cli", type=Path, help="path to an extracted gzindex.js")
    target.add_argument("--native", type=Path, help="path to an extracted gzindex executable")
    args = parser.parse_args()

    try:
        if args.native:
            binary = args.native.resolve()
            command = [str(binary)]
            probe = [str(binary.with_name("gzindex_probe" + binary.suffix))]
        else:
            binary = args.cli
            if binary is None:
                result = subprocess.run(
                    ["moon", "build", "--target", "js", "--release", "-q"],
                    cwd=ROOT, capture_output=True,
                )
                require(result.returncode == 0, "MoonBit JS build")
                binary = ROOT / "_build/js/release/build/cmd/gzindex/gzindex.js"
                probe_path = ROOT / "_build/js/release/build/examples/gzindex_probe/gzindex_probe.js"
            else:
                probe_path = binary.with_name("gzindex_probe.js")
            command = ["node", str(binary.resolve())]
            probe = ["node", str(probe_path.resolve())]

        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary)

            def run(*arguments, failure=None):
                result = subprocess.run(
                    [*command, *map(str, arguments)], cwd=folder, capture_output=True,
                )
                if failure is None:
                    require(result.returncode == 0, f"CLI {arguments[0]}")
                else:
                    label, diagnostic = failure
                    require(result.returncode == 1 and not result.stdout
                            and diagnostic.lower() in result.stderr.lower(), label)
                return result.stdout

            print("MoonGzIndex acceptance demo")
            log_excerpt(run, folder)
            print("[2/4] Checkpoint resume")
            result = subprocess.run(probe, cwd=folder, capture_output=True)
            require(result.returncode == 0, "checkpoint probe")
            lines = result.stdout.decode("ascii").splitlines()
            require(len(lines) == 4 and lines[-1] == "  Prefix skipped and bytes match: PASS",
                    "checkpoint probe output")
            print("\n".join(lines))
            archive_preview(run, folder)
            error_recovery(run, folder)
            print("RESULT: PASS")
    except DemoFailure as error:
        print(f"RESULT: FAIL ({error})", file=sys.stderr)
        return 1
    except (OSError, ValueError, EOFError):
        print("RESULT: FAIL (fixture, runtime or output unavailable)", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(newline="\n")
    raise SystemExit(main())
