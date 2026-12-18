"""Package and smoke-test a native CLI executable built by MoonBit."""

import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

from package_cli import ROOT, encode_archive


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--core-dir", type=Path, default=Path.home() / ".moon/lib/core")
    args = parser.parse_args()
    executable = "gzindex.exe" if os.name == "nt" else "gzindex"
    bundle = encode_archive({
        executable: args.executable.read_bytes(),
        "demo.py": (ROOT / "tools/demo.py").read_bytes(),
        "LICENSE": (ROOT / "LICENSE").read_bytes(),
        "MOONBIT-CORE-LICENSE": (args.core_dir / "LICENSE").read_bytes(),
        "MOONBIT-CORE-NOTICE": (args.core_dir / "NOTICE").read_bytes(),
        "README.txt": (
            f"Run {executable} --help to list commands. "
            f"Run python demo.py --native {executable} for a self-checking demo.\n"
        ).encode(),
    }, executables={executable})
    args.destination.write_bytes(bundle)
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder)
        with zipfile.ZipFile(args.destination) as archive:
            archive.extractall(path)
            (path / executable).chmod(archive.getinfo(executable).external_attr >> 16)
        subprocess.run([sys.executable, str(path / "demo.py"), "--native",
                        str(path / executable)], check=True)
    digest = hashlib.sha256(bundle).hexdigest()
    args.destination.with_name(args.destination.name + ".sha256").write_bytes(
        f"{digest}  {args.destination.name}\n".encode("ascii")
    )


if __name__ == "__main__":
    main()
