"""Run a self-contained MoonGzIndex demonstration using a generated gzip."""

import gzip
from pathlib import Path
import subprocess
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]


def run(*arguments):
    result = subprocess.run(
        ["moon", "run", "--target", "js", "cmd/gzindex", "--", *map(str, arguments)],
        cwd=ROOT, stdout=subprocess.PIPE, check=True,
    )
    return result.stdout


def main():
    prefix = b"archive record: warmup\n" * 10000
    payload = b"archive record: target\n"
    encoder = zlib.compressobj(wbits=31)
    stream = encoder.compress(prefix) + encoder.flush(zlib.Z_BLOCK)
    stream += encoder.compress(payload) + encoder.flush()
    assert gzip.decompress(stream) == prefix + payload
    with tempfile.TemporaryDirectory() as temporary:
        source = Path(temporary) / "records.gz"
        source.write_bytes(stream)
        run("build", source, 4096)
        info = run("info", source).decode("ascii")
        count = int(info.split("checkpoints=")[1])
        assert count > 1, info
        actual = run("read", source, len(prefix), len(payload))
        assert actual == payload
        print(info, end="")
        print("range=" + actual.decode("ascii").strip())
        print(run("verify", source).decode("ascii"), end="")


if __name__ == "__main__":
    main()
