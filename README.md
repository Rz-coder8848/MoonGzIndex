# MoonGzIndex

[简体中文](README.zh-CN.md)

MoonGzIndex reads byte ranges from existing gzip files. Build a reusable index once, then resume DEFLATE at the preceding checkpoint, even inside a single gzip member.

The reader accepts concatenated gzip members and zero padding after a member trailer.

Windows and Linux CI built and tested v0.11.1 with `moonc 1.0.0-rc3`. [Build and test logs](https://github.com/Rz-coder8848/MoonGzIndex/actions/runs/51916714038)

Download the native Windows x64 or Linux x64 CLI and run it with `--help`. Each ZIP includes a self-checking example. [Downloads](https://github.com/Rz-coder8848/MoonGzIndex/releases/latest) · [Test results](docs/verification.md)

## One-command acceptance demo

Download the [acceptance demo bundle](https://github.com/Rz-coder8848/MoonGzIndex/releases/tag/v0.11.1) for Windows or Linux. Run `python demo.py --native ./gzindex` after extracting it. On Windows use `./gzindex.exe`. The native demo needs Python 3.8 or newer. It generates all inputs locally and checks log extraction, checkpoint resume, binary export, and error recovery.

From the repository root, the same demo runs with MoonBit, Node.js 24 and Python 3.8 or newer.

~~~sh
python tools/demo.py
~~~

See the [acceptance guide](docs/demo.md) and [expected output](tools/demo.expected.txt).

## CLI

The [GitHub release](https://github.com/Rz-coder8848/MoonGzIndex/releases/latest) includes a CLI ZIP. The ZIP comes from the verified Linux CI build and has an accompanying SHA-256 file. Extract it and run node gzindex.js --help with Node.js 24. To compile and run from the repository, use MoonBit and Node.js 24 with a local gzip file named sample.gz.

~~~sh
moon run --target js cmd/gzindex -- build sample.gz
moon run --target js cmd/gzindex -- info sample.gz --json
moon run --target js cmd/gzindex -- read sample.gz 1024 64 -o slice.bin
moon run --target js cmd/gzindex -- verify sample.gz
~~~

Build creates sample.gz.mgzi. Default builds start with 1 MiB target spacing and spread checkpoints farther apart as needed to stay within the 64 MiB sidecar budget. A positive interval after the path requests a fixed target and reports a capacity error if the index grows too large. Actual gaps depend on DEFLATE block boundaries. Read reuses the sidecar if present and otherwise builds an index in memory. Loading samples the start, middle and end of the compressed source. Changes elsewhere can silently produce stale bytes. Rebuild after any source change. Without -o, read sends bytes to stdout and diagnostics to stderr. Use -o or --output to create a new file. The CLI stages output in the destination directory and publishes it after successful decoding and flushing. Existing destinations are preserved. Verify scans all members and checks CRC32 and ISIZE. When a sidecar exists, it also checks each saved checkpoint against the decoded block position, original byte offset and history window. A mismatch is reported with a rebuild instruction.

Use known byte offsets to extract archived log entries, sample a compressed dataset repeatedly, or preview part of a binary archive.

### Keep the index in another directory

Set --index PATH on build, read, info and verify to use a specified sidecar. This is useful when the gzip directory is read-only or indexes are stored separately.

~~~sh
node gzindex.js build archive/sample.gz --index indexes/sample.mgzi
node gzindex.js read archive/sample.gz 1024 64 --index indexes/sample.mgzi
node gzindex.js verify archive/sample.gz --index indexes/sample.mgzi
~~~

Create the destination directory first. With --index, build preserves existing files. For new files created by --index or -o, Node.js and POSIX native builds require hard links. Windows native builds use MoveFileExW. To rebuild, choose a new destination. Read, info and verify require the explicit path to exist and use it even if a colocated sidecar also exists.

### Limit full scans

Build, verify and queries with --verify-on-load accept --max-output BYTES. The limit applies to cumulative uncompressed bytes across all gzip members. A stream ending exactly at the limit still has its trailers checked. A build that exceeds the limit leaves any existing sidecar intact.

~~~sh
moon run --target js cmd/gzindex -- build sample.gz 1048576 --max-output 1073741824
moon run --target js cmd/gzindex -- verify sample.gz --max-output 1073741824
~~~

Library callers can set max_output_bytes on build_index, build_index_from, verify_source and Index::verify. This bound covers decoded bytes. A positioned source may still prefetch compressed input, and the option does not bound execution time or header parsing.

### Control implicit indexing

Read and info accept --require-index to reject a query when the sidecar is missing. Without that flag, a missing sidecar is built in memory. You can cap that temporary build with --max-output BYTES.

~~~sh
moon run --target js cmd/gzindex -- read sample.gz 1024 64 --require-index -o slice.bin
moon run --target js cmd/gzindex -- info sample.gz --json --max-output 1073741824
~~~

By default --max-output limits temporary builds. Add `--verify-on-load` to read or info to scan the whole gzip and validate every saved checkpoint before producing output. The scan honors --max-output even with an existing index. If the index is missing, the temporary build already validates the stream in one pass. Combine with --require-index to require a saved index. Each verified query costs a full scan. Keep the source stable throughout and use trusted indexes. Changes compatible with every checkpoint can pass verification. Rebuild after replacing the source.

~~~sh
node gzindex.js read sample.gz 1024 64 --require-index --verify-on-load --max-output 1073741824 -o checked.bin
node gzindex.js info sample.gz --verify-on-load --json
~~~

### Tune checkpoint spacing

Use info FILE --json to inspect compressed and uncompressed size, checkpoint count, saved history bytes, encoded sidecar size and the longest uncompressed span between checkpoints. The span includes the final checkpoint to EOF. It indicates how much data may need to be decoded before reaching a target byte. Requested spacing is a target because checkpoints occur only at DEFLATE block boundaries.

The JSON fields compressed_bytes, uncompressed_bytes and max_checkpoint_span_bytes are decimal strings to preserve 64-bit precision. checkpoints, history_bytes and sidecar_bytes are JSON integers. info FILE continues to print the two original text fields. Library callers can use Index::stats() to obtain the metrics without accessing the gzip source.

## Native CLI

Download the Windows x64 or Linux x64 native ZIP and extract it locally. Run `gzindex.exe --help` on Windows or `./gzindex --help` on Linux. The native executable runs without Node.js and accepts the same commands and sidecar files. Python is optional for the bundled demo. See the [release page](https://github.com/Rz-coder8848/MoonGzIndex/releases/latest).

Build with `moon build --target native --release`. Use MSVC in an x64 developer shell on Windows, or the system C toolchain on Linux. Moon prints the executable path. Try the bundled examples with `python demo.py --native ./gzindex`, using `./gzindex.exe` on Windows.

## MoonBit library

~~~sh
moon add Rz-coder8848/moon_gzindex@0.11.1
~~~

Import the module in your consumer's `moon.pkg`.

~~~moonbit
import {
  "Rz-coder8848/moon_gzindex" @gzindex,
}
~~~

~~~moonbit
fn extract(compressed : Bytes) -> Bytes raise {
  let index = @gzindex.build_index(compressed)
  let reopened = @gzindex.load_index(index.to_sidecar(), compressed)
  reopened.read_range(1024L, 64)
}
~~~

For files, build_index_from and load_index_from accept the compressed size and a positioned-read callback. Keep the source open and immutable. The callback must return the requested number of bytes. Offsets are signed 64-bit values. read_range returns a Bytes value and accepts a nonnegative 32-bit length. For large reads, read_range_to accepts a nonnegative 64-bit length and delivers chunks of at most 64 KiB to a callback. Reads reaching EOF return the remaining bytes, and a start past EOF is an error.

The library also exposes Index::verify for checking a loaded index and verify_source for checking a gzip source without allocating an index.

The CLI reads through a 64 KiB input cache. CLI output is streamed in chunks of at most 64 KiB. Memory also scales with the checkpoint index. Large reads that fail midway can leave a partial output stream, so check the exit status before using redirected output. The sidecar is capped at 64 MiB. Increase checkpoint spacing if a file reaches that limit. The indexed formats are standard gzip and concatenated gzip members. Use trusted sidecars and rebuild the index after source changes.

### Batch reads

For a group of known record offsets, use index.read_ranges to coalesce overlapping or adjacent reads. The results follow the original request order, including duplicates and empty ranges. Each range uses the same EOF rules as read_range. The batch API keeps the results in memory. Use read_range_to when you need to stream a large range.

~~~moonbit
fn extract_batch(index : @gzindex.Index) -> Array[Bytes] raise {
  let requests : Array[@gzindex.ByteRange] = [
    { offset: 2048L, length: 512 },
    { offset: 1800L, length: 512 },
  ]
  index.read_ranges(requests[:])
}
~~~

Try the dataset example. It uses unsorted and overlapping record ranges and crosses a gzip member boundary.

~~~sh
moon run --target wasm-gc examples/batch
~~~

## Tests

~~~sh
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc
python tools/test_cli.py
python tools/test_corpus.py
~~~

The CLI checks compare byte ranges with independent Python gzip streams, exercise mixed block types and member boundaries, reopen sidecars in separate processes, and validate error paths. The library tests also verify that a late read uses file offsets close to the requested range.

[Design and references](docs/design.md) · [Sidecar format](docs/index-format.md) · [Verification](docs/verification.md)

## Try the submission version

The [original submission instructions](https://github.com/Rz-coder8848/MoonGzIndex/blob/97030d56086929e5c7cbf3840f1facecd4a4467c/README.md#try-the-submission-version) apply to commit `97030d5`. For final review, use the [v0.11.1 demo](docs/demo.md) or the [中文验收指南](docs/demo.zh-CN.md).

Apache-2.0.
