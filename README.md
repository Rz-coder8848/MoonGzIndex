# MoonGzIndex

MoonGzIndex reads byte ranges from existing gzip files. Build a reusable index once, then resume DEFLATE at the preceding checkpoint, even inside a single gzip member.

## CLI

Use MoonBit and Node.js 24. From the repository root, run these commands with a local gzip file named sample.gz.

~~~sh
moon run --target js cmd/gzindex -- build sample.gz
moon run --target js cmd/gzindex -- info sample.gz
moon run --target js cmd/gzindex -- read sample.gz 1024 64 > slice.bin
moon run --target js cmd/gzindex -- verify sample.gz
~~~

Build creates sample.gz.mgzi. Pass a positive interval after the path to change the default target spacing of 1 MiB. Actual gaps depend on DEFLATE block boundaries. Read reuses the sidecar if present and otherwise builds an index in memory. A stale or corrupt sidecar is an error. Rebuild it with build. Read sends bytes to stdout and diagnostics to stderr. Verify validates CRC32 and ISIZE across all members.

Use known byte offsets to extract archived log entries, sample a compressed dataset repeatedly, or preview part of a binary archive.

## MoonBit library

~~~sh
moon add Rz-coder8848/moon_gzindex
~~~

Import the module as @gzindex.

~~~moonbit
fn extract(compressed : Bytes) -> Bytes raise {
  let index = @gzindex.build_index(compressed)
  let reopened = @gzindex.load_index(index.to_sidecar(), compressed)
  reopened.read_range(1024L, 64)
}
~~~

For files, build_index_from and load_index_from accept the compressed size and a positioned-read callback. Keep the source open and immutable. The callback must return the requested number of bytes. Offsets are signed 64-bit values. A call returns up to the specified nonnegative 32-bit length. Reads reaching EOF return the remaining bytes, and a start past EOF is an error.

The CLI reads through a 64 KiB input cache. Memory also scales with the index and requested output. The sidecar is capped at 64 MiB. Increase checkpoint spacing if a file reaches that limit. The indexed formats are standard gzip and concatenated gzip members. Use trusted sidecars and rebuild the index after source changes.

## Tests

~~~sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc
python tools/test_cli.py
~~~

The CLI checks compare byte ranges with independent Python gzip streams, exercise mixed block types and member boundaries, reopen sidecars in separate processes, and validate error paths. The library tests also verify that a late read uses file offsets close to the requested range.

[Design and references](docs/design.md) · [Sidecar format](docs/index-format.md) · [Verification](docs/verification.md)

Apache-2.0.
