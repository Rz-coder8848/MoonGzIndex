"""Build and package the Node.js CLI with the MoonBit core notices."""

import argparse
import gzip
import hashlib
from pathlib import Path
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
QUICK_START = """MoonGzIndex CLI

Requires Node.js 24. Run node gzindex.js --help for all commands.

  node gzindex.js build sample.gz
  node gzindex.js read sample.gz 1024 64 -o slice.bin
  node gzindex.js verify sample.gz

The input offsets are measured in uncompressed bytes. The -o option creates
a new output file and requires a local filesystem with hard-link support.
Full documentation is at https://github.com/Rz-coder8848/MoonGzIndex.
"""


def package(destination, core):
    license_bytes = (core / "LICENSE").read_bytes()
    notice_bytes = (core / "NOTICE").read_bytes()
    subprocess.run(
        ["moon", "build", "--release", "--target", "js"], cwd=ROOT, check=True
    )
    cli = ROOT / "_build/js/release/build/cmd/gzindex/gzindex.js"
    with zipfile.ZipFile(destination, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("gzindex.js", cli.read_bytes())
        archive.writestr("README.txt", QUICK_START)
        archive.writestr("LICENSE", (ROOT / "LICENSE").read_bytes())
        archive.writestr("MOONBIT-CORE-LICENSE", license_bytes)
        archive.writestr("MOONBIT-CORE-NOTICE", notice_bytes)


def smoke(destination):
    with tempfile.TemporaryDirectory() as temporary:
        folder = Path(temporary)
        with zipfile.ZipFile(destination) as archive:
            (folder / "gzindex.js").write_bytes(archive.read("gzindex.js"))
        source = folder / "sample.gz"
        plain = bytes(range(256)) * 600
        source.write_bytes(gzip.compress(plain))
        output = folder / "slice.bin"

        def run(*args):
            subprocess.run(
                ["node", "gzindex.js", *map(str, args)],
                cwd=folder,
                capture_output=True,
                check=True,
            )

        index_directory = folder / "indexes"
        index_directory.mkdir()
        sidecar = index_directory / "release.mgzi"
        run("build", source, "--index", sidecar)
        run("read", source, 3, 138000, "-o", output, "--index", sidecar)
        run("verify", source, "--index", sidecar)
        assert output.read_bytes() == plain[3:138003]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--core-dir", type=Path, default=Path.home() / ".moon/lib/core")
    args = parser.parse_args()
    package(args.destination, args.core_dir)
    smoke(args.destination)
    digest = hashlib.sha256(args.destination.read_bytes()).hexdigest()
    print(f"{digest}  {args.destination.name}")


if __name__ == "__main__":
    main()
