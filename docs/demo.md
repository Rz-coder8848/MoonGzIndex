# MoonGzIndex acceptance demo

Download and extract a [v0.11.1 bundle](https://github.com/Rz-coder8848/MoonGzIndex/releases/tag/v0.11.1) in a directory with a writable temporary directory (Node.js and POSIX builds require hard links). Run the matching command from the extracted directory with Python 3.8 or newer.

| Bundle | Command |
| --- | --- |
| Windows x64 native | `python demo.py --native ./gzindex.exe` |
| Linux x64 native | `python3 demo.py --native ./gzindex` |
| Node.js 24 | `python demo.py --cli gzindex.js` |

Each ZIP has a companion SHA-256 file. On Windows use `Get-FileHash -Algorithm SHA256 <zip>` and compare the digest. On Linux run `sha256sum -c <zip>.sha256` beside the ZIP. On Linux, if the extractor drops executable permissions, use `chmod +x gzindex gzindex_probe`.

All fixtures are generated locally in a temporary directory. A successful run exits zero and ends with `RESULT: PASS`. A failed check prints the scenario name and exits nonzero. See the [complete expected transcript](../tools/demo.expected.txt). CI compares the stdout of all three extracted bundles to that transcript byte for byte.

| Scenario | Evidence |
| --- | --- |
| Single-member log | Build an index, reuse it in another process, compare the 31-byte alert with Python gzip, and verify the whole member |
| Checkpoint resume | Query 500 bytes at uncompressed offset 820000. Instrument the positioned source callback after sidecar loading. The fixture needs 65,536 requested bytes, all starting beyond compressed offset 700000 |
| Archive export | Use Python tar metadata for the payload offset. Export 64 bytes with an external sidecar and compare them with Python's tar reader |
| Errors and recovery | Reject missing, corrupt and stale indexes. Rebuild and retry. Check EOF, output and index preservation, and CRC rejection |

The probe reports bytes requested through the positioned callback during the query, including prefetch. Index building and load-time fingerprint reads happen before measurement. `verify` scans the full gzip stream and checks its trailers. See [checkpoint design and limitations](design.md).

## From source and from Mooncakes

Run `python tools/demo.py` from the repository root with MoonBit, Node.js 24 and Python 3.8 or newer. Run `moon run --target wasm-gc examples/batch` for the library example.

To try the example as a consumer, create a separate module with `moon new gzindex_consumer`, then run `moon add Rz-coder8848/moon_gzindex@0.11.1` within it. Copy [main.mbt](../examples/batch/main.mbt) and [moon.pkg](../examples/batch/moon.pkg) into a new `batch` subdirectory of the consumer. Run `moon run --target wasm-gc batch`. The example checks three ranges in request order and streams 48 bytes across the gzip member boundary. Initial installation uses the registry.
