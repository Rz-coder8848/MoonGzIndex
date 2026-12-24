"""Package and smoke-test a native CLI executable built by MoonBit."""

import argparse
import hashlib
import os
from pathlib import Path
import tempfile
import zipfile

from package_cli import ROOT, check_demo, encode_archive


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--core-dir", type=Path, default=Path.home() / ".moon/lib/core")
    args = parser.parse_args()
    executable = "gzindex.exe" if os.name == "nt" else "gzindex"
    probe = "gzindex_probe.exe" if os.name == "nt" else "gzindex_probe"
    built_probe = (args.executable.parents[2] / "examples/gzindex_probe"
                   / ("gzindex_probe" + args.executable.suffix))
    bundle = encode_archive({
        executable: args.executable.read_bytes(),
        probe: built_probe.read_bytes(),
        "demo.py": (ROOT / "tools/demo.py").read_bytes(),
        "LICENSE": (ROOT / "LICENSE").read_bytes(),
        "MOONBIT-CORE-LICENSE": (args.core_dir / "LICENSE").read_bytes(),
        "MOONBIT-CORE-NOTICE": (args.core_dir / "NOTICE").read_bytes(),
        "README.txt": (
            f"Run {executable} --help to list commands. "
            f"Run python demo.py --native {executable} for a self-checking demo.\n"
        ).encode(),
    }, executables={executable, probe})
    args.destination.write_bytes(bundle)
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder)
        with zipfile.ZipFile(args.destination) as archive:
            archive.extractall(path)
            for name in (executable, probe):
                (path / name).chmod(archive.getinfo(name).external_attr >> 16)
        check_demo(path / "demo.py", "--native", executable)
    digest = hashlib.sha256(bundle).hexdigest()
    args.destination.with_name(args.destination.name + ".sha256").write_bytes(
        f"{digest}  {args.destination.name}\n".encode("ascii")
    )


if __name__ == "__main__":
    main()
