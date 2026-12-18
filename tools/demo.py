"""Demonstrate indexed log and binary archive reads with generated fixtures."""

import argparse
import gzip
import io
from pathlib import Path
import subprocess
import tarfile
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]


def log_excerpt(run, directory):
    prefix = b"INFO archive replayed historical record\n" * 10000
    expected = b"WARN queue lag exceeded 500 ms\n"
    encoder = zlib.compressobj(wbits=31)
    stream = encoder.compress(prefix) + encoder.flush(zlib.Z_BLOCK)
    stream += encoder.compress(expected) + encoder.flush()
    assert gzip.decompress(stream) == prefix + expected

    source = directory / "operations.log.gz"
    source.write_bytes(stream)
    run("build", source, 4096)
    info = run("info", source).decode("ascii")
    assert int(info.split("checkpoints=")[1]) > 1, info
    actual = run("read", source, len(prefix), len(expected), "--require-index")
    assert actual == expected
    assert run("verify", source) == f"verified_bytes={len(prefix) + len(expected)}\n".encode()
    print("Log excerpt:", actual.decode("ascii").strip())


def archive_preview(run, directory):
    contents = bytes(range(256)) * 1024
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w", format=tarfile.USTAR_FORMAT) as archive:
        entry = tarfile.TarInfo("preview.bin")
        entry.size = len(contents)
        archive.addfile(entry, io.BytesIO(contents))
    plain_archive = buffer.getvalue()
    with tarfile.open(fileobj=io.BytesIO(plain_archive), mode="r:") as archive:
        payload_offset = archive.getmember("preview.bin").offset_data

    archive_path = directory / "binary.tar.gz"
    archive_path.write_bytes(gzip.compress(plain_archive, mtime=0))
    index_dir = directory / "external index"
    index_dir.mkdir()
    sidecar = index_dir / "archive.mgzi"
    output = directory / "preview.bin"
    sample_offset = 197123
    length = 64
    run("build", archive_path, "--index", sidecar)
    run("read", archive_path, payload_offset + sample_offset, length,
        "--index", sidecar, "-o", output)
    assert output.read_bytes() == contents[sample_offset : sample_offset + length]
    assert not Path(str(archive_path) + ".mgzi").exists()
    print(f"Archive preview: verified {length} binary bytes at payload offset {sample_offset}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    target = parser.add_mutually_exclusive_group()
    target.add_argument("--cli", type=Path, help="path to an extracted gzindex.js")
    target.add_argument("--native", type=Path, help="path to a native gzindex executable")
    args = parser.parse_args()
    if args.native:
        command = [str(args.native.resolve())]
    elif args.cli:
        command = ["node", str(args.cli.resolve())]
    else:
        command = ["moon", "run", "--target", "js", "cmd/gzindex", "--"]

    def run(*arguments):
        result = subprocess.run(
            [*command, *map(str, arguments)],
            cwd=ROOT, stdout=subprocess.PIPE, check=True,
        )
        return result.stdout

    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        log_excerpt(run, directory)
        archive_preview(run, directory)


if __name__ == "__main__":
    main()
