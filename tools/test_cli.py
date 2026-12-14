"""Compare the public CLI against Python gzip on files with known contents."""

import gzip
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def read(path, offset, length):
    return subprocess.run(
        ["moon", "run", "--target", "js", "cmd/gzindex", "--",
         "read", str(path), str(offset), str(length)],
        cwd=ROOT,
        capture_output=True,
        check=False,
    )


def main():
    first = bytes(range(256)) * 1200
    second = b"\x00\xffsecond member\n"
    compressed = gzip.compress(first) + gzip.compress(b"") + gzip.compress(second)
    expected = gzip.decompress(compressed)
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "sample with spaces.gz"
        path.write_bytes(compressed)
        for offset, length in [(65535, 15), (len(first) - 2, 10),
                               (len(first), 100), (len(expected), 1)]:
            result = read(path, offset, length)
            assert result.returncode == 0, result.stderr
            assert result.stdout == expected[offset : offset + length]
        result = read(path, len(expected) + 1, 1)
        assert result.returncode != 0 and not result.stdout and result.stderr
        path.write_bytes(compressed[:-1])
        result = read(path, 0, 1)
        assert result.returncode != 0 and not result.stdout and result.stderr
    print("CLI matches Python gzip in four range cases and rejects two invalid requests.")


if __name__ == "__main__":
    main()
