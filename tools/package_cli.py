"""Build and package the Node.js CLI with the MoonBit core notices."""

import argparse
import gzip
import hashlib
import io
from pathlib import Path
import subprocess
import sys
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
For the offline acceptance demo, run python demo.py --cli gzindex.js.
Full documentation is at https://github.com/Rz-coder8848/MoonGzIndex.
"""


def collect_inputs(core):
    license_bytes = (core / "LICENSE").read_bytes()
    notice_bytes = (core / "NOTICE").read_bytes()
    subprocess.run(
        ["moon", "build", "--release", "--target", "js"], cwd=ROOT, check=True
    )
    cli = ROOT / "_build/js/release/build/cmd/gzindex/gzindex.js"
    probe = ROOT / "_build/js/release/build/examples/gzindex_probe/gzindex_probe.js"
    return {
        "gzindex.js": cli.read_bytes(),
        "gzindex_probe.js": probe.read_bytes(),
        "README.txt": QUICK_START.encode("utf-8"),
        "demo.py": (ROOT / "tools/demo.py").read_bytes(),
        "LICENSE": (ROOT / "LICENSE").read_bytes(),
        "MOONBIT-CORE-LICENSE": license_bytes,
        "MOONBIT-CORE-NOTICE": notice_bytes,
    }


def encode_archive(inputs, executables=()):
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as archive:
        for name in sorted(inputs):
            data = inputs[name]
            if name in {"demo.py", "LICENSE", "MOONBIT-CORE-LICENSE", "MOONBIT-CORE-NOTICE", "README.txt"}:
                data = data.replace(b"\r\n", b"\n")
            member = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            member.create_system = 3
            member.external_attr = (0o100755 if name in executables else 0o100644) << 16
            archive.writestr(member, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    return out.getvalue()



def check_demo(script, *arguments):
    expected = (ROOT / "tools/demo.expected.txt").read_bytes().replace(b"\r\n", b"\n")
    result = subprocess.run(
        [sys.executable, str(script), *arguments],
        cwd=script.parent, stdout=subprocess.PIPE, check=True,
    )
    if result.stdout != expected:
        sys.stderr.buffer.write(result.stdout)
        raise RuntimeError("acceptance demo output differs from tools/demo.expected.txt")
    sys.stdout.buffer.write(result.stdout)


def smoke(destination):
    with tempfile.TemporaryDirectory() as temporary:
        folder = Path(temporary)
        with zipfile.ZipFile(destination) as archive:
            for name in ("gzindex.js", "gzindex_probe.js", "demo.py"):
                archive.extract(name, folder)
        source = folder / "sample.gz"
        plain = bytes(range(256)) * 600
        split = len(plain) // 2
        first = gzip.compress(plain[:split], mtime=0)
        last = gzip.compress(plain[split:], mtime=0)
        source.write_bytes(first + bytes(65537) + last + b"\0")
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
        check_demo(folder / "demo.py", "--cli", "gzindex.js")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--core-dir", type=Path, default=Path.home() / ".moon/lib/core")
    parser.add_argument("--check-reproducible", action="store_true")
    parser.add_argument("--checksum-file", type=Path)
    args = parser.parse_args()

    inputs = collect_inputs(args.core_dir)
    bundle = encode_archive(inputs)
    if args.check_reproducible:
        reversed_inputs = dict(reversed(list(inputs.items())))
        if bundle != encode_archive(reversed_inputs):
            raise RuntimeError("repeat packaging produced different ZIP bytes")
        print("Repeat packaging produced identical ZIP bytes.")
    args.destination.write_bytes(bundle)
    smoke(args.destination)
    digest = hashlib.sha256(bundle).hexdigest()
    manifest = f"{digest}  {args.destination.name}\n"
    if args.checksum_file is not None:
        args.checksum_file.write_bytes(manifest.encode("utf-8"))
    print(manifest, end="")



if __name__ == "__main__":
    main()
