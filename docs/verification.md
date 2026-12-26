# Verification

Run the check, build and test commands in the README. Windows and Linux CI cover Wasm GC, Node.js and native CLI runs, including both directions of native and JS sidecar reuse. Linux also runs native library tests, a concatenated-member 4 GiB test and a single-member 4 GiB CLI test.

From a clean checkout, the following commands reproduce the checks for formatting, committed API signatures and the generated fixture. Each CI job logs the installed MoonBit toolchain version.

~~~sh
moon fmt --check
moon info
python tools/generate_fixture.py
git diff --exit-code -- '*.mbti' fixture_wbtest.mbt
~~~

| Area | Reproducible check |
| --- | --- |
| Core range reads | Compare byte slices across members and within single stored, fixed and dynamic DEFLATE streams |
| Checkpoint restoration | Resume a fixed block using history and correctly align a following stored block |
| Verified queries | Change the bytes used by a DEFLATE back-reference outside all samples. Reject a stale read before stdout, file creation or JSON output. Check scan limits, external indexes and recovery |
| CLI diagnostics | Compare native and Node stderr and exit status. Reject Linux FIFOs for both source and index within a subprocess timeout |
| Full sidecar verification | Detect stale history in a valid replacement gzip with identical size and identical sampled regions |
| End-to-end scenarios | Reproduce log excerpt, fixed-width dataset sampling, and binary archive preview using generated inputs and verified output |
| Batch reads | Preserve request order and EOF behavior, reject invalid ranges before positioned I/O, and assert that coalescing reduces compressed bytes requested by more than half on the overlap fixture |
| Index statistics | Check JSON byte counts and spacing against an independent decoder of the saved sidecar |
| Query scan policy | Require an existing sidecar, bound temporary scans, and confirm a corrupt sidecar is rejected without a fallback |
| Separate index storage | Build the index in another directory, use it across all query commands, and preserve an existing destination and the gzip source |
| Saved indexes | Build and reopen across processes, reject malformed sidecars and detect a source mismatch |
| Positioned I/O | Assert that reopening and reading a late checkpoint skips the source prefix |
| Large logical range | Read across 4 GiB in a 4,097-member concatenated file and check the bytes on both sides |
| Full-scan limits | Enforce cumulative limits across members, stop fetching early on a large stored gzip, and preserve the old sidecar after an over-budget build |
| Input errors | Reject invalid ranges, bad CRCs, truncation, and a sidecar with a bad checksum |
| Bounded output | Stream across output chunks and members, handle sink failures, and clamp 64-bit lengths at EOF |
| Header and window boundaries | Reject an invalid header CRC and resume a distance-32,768 back-reference from a saved checkpoint |
| Zero-padded gzip | Reopen a saved index, compare a cross-member range against Python gzip, and reject leading padding and non-member trailing bytes |
| File export | Verify exact bytes, preserve existing destinations, and clean up after a failure following partial decoding |
| CLI behavior | Keep binary bytes on stdout and preserve the previous sidecar after a failed build |

## In-process range matrix

~~~sh
moon test --target wasm-gc -f '10000 saved-index ranges match independent gzip fixtures'
~~~

The matrix exercises 2,500 reads on each of four committed gzip fixtures. The fixtures begin with stored, fixed Huffman, or dynamic Huffman blocks, or concatenate three members including an empty one. The test builds and serializes each index, reloads it, and compares every requested slice against known original bytes. It covers checkpoint resumes, EOF clamping, and reads that cross member boundaries. A failure identifies the fixture, query number, byte offset and length.

The fixture generator uses Python zlib, then independently verifies the original bytes with Python gzip. Run python tools/generate_range_matrix.py to generate the MoonBit test literals. The compressed byte layout may differ when using a different zlib version, so CI tests the committed fixtures.

## Independent gzip corpus

To check upstream release archives, pass the native binary to `python tools/test_acceptance.py PATH --upstream`. The harness downloads three pinned archives, verifies their SHA-256 checksums, validates every gzip trailer and compares 16 indexed ranges per archive with Python gzip. The archives stay in a temporary directory and are not redistributed with the source.

| Upstream release asset | Project license |
| --- | --- |
| [zlib 1.3.1](https://github.com/madler/zlib/releases/tag/v1.3.1) | zlib |
| [jq 1.7.1](https://github.com/jqlang/jq/releases/tag/jq-1.7.1) | MIT, with bundled component notices |
| [Expat 2.7.3](https://github.com/libexpat/libexpat/releases/tag/R_2_7_3) | MIT, with bundled component notices |

Use `--large` to verify that explicit 1 MiB spacing hits the 64 MiB cap on a single 4 GiB member, that default spacing succeeds, and that a range crosses 4 GiB with exact bytes. This also verifies the resulting index against the original source.

Run the default seeded corpus or supply a new seed.

~~~sh
python tools/test_corpus.py --seed 20261216 --artifacts _build/corpus-failures
~~~

The suite crosses four payload layouts with six zlib compression profiles. It checks 24 gzip files, 192 exact range results, and six deliberately invalid files. Generated cases include empty and concatenated members, repeated and random bytes, and Z_BLOCK and Z_SYNC_FLUSH boundaries. Python gzip supplies expected bytes independently. Failed comparisons preserve the fixture, sidecar when available, seed, and command metadata for replay. Windows and Linux CI run the same corpus.

To test an extracted release without rebuilding, pass --cli /path/to/gzindex.js. This configuration requires Python and Node.js 24.

## Release bundle

Use Node.js 24, Python 3 and MoonBit to package the CLI.

~~~sh
python tools/package_cli.py MoonGzIndex-node24.zip --check-reproducible --checksum-file MoonGzIndex-node24.zip.sha256
~~~

The script includes the project license and MoonBit core license and notices. It runs the JavaScript entry point extracted from the ZIP, builds an index, and exports and checks a range spanning two gzip members separated by zero padding. The packer fixes ZIP member order, timestamps and permissions. The reproducibility check packages identical input bytes twice, with reversed input order on the second pass, and requires identical output bytes. This check concerns ZIP packaging with the same compiled JavaScript, notices and compression implementation.

The release ZIP comes from the successful Linux GitHub Actions job for the release commit. Both platforms run the extracted CLI before uploading the bundle and checksum. The release publishes a SHA-256 checksum file alongside the ZIP. To verify on Linux, run sha256sum -c with the downloaded checksum file as its argument. In PowerShell, run Get-FileHash -Algorithm SHA256 on the ZIP and compare the result with the checksum file.

## Checkpoint spacing

The CLI regression suite creates a 204,800-byte stored gzip from 800 copies of byte values 0 through 255, compares JSON to the binary sidecar, and verifies that both configurations return the same expected byte range. This is one measured fixture.

| Target interval | Checkpoints | Sidecar bytes | Largest uncompressed span |
| --- | ---: | ---: | ---: |
| 1,048,576 bytes | 1 | 60 | 204,800 bytes |
| 1 byte | 4 | 98,436 | 65,531 bytes |

The span is a distance in the uncompressed stream. It can exceed the target interval when DEFLATE supplies no intervening block boundary. Smaller spans trade extra sidecar storage for less potential decoding before a range.

## CLI benchmark

### Compare with indexed_gzip

Build the native CLI with `moon build --target native --release`. Install `indexed_gzip==1.10.3` into a Python environment and pass the executable path printed by Moon to `python tools/benchmark_indexed_gzip.py PATH`. Linux CI runs this comparison and prints the timings.

Both tools use the same stored and dynamic gzip inputs, a 1 MiB checkpoint spacing target, and the same seeded sequence of 12 queries per trial. Each query reads 2 KiB and is checked against the original bytes. The script alternates tool order, records each index size, and reports median build and read times. A timed read starts a fresh process and loads its saved index. Python startup and import time are included, so these numbers characterize command-line use. CI checks byte equality without imposing a timing threshold.

On the Linux x64 runner with Python 3.12.16, five builds and 60 queries per tool and fixture produced the following medians. Index sizes reflect each format and its checkpoint placement. [CI benchmark log](https://github.com/Rz-coder8848/MoonGzIndex/actions/runs/50277688213/job/155075670382).

| Fixture | Tool | Index bytes | Build median (ms) | One-shot read median (ms) |
| --- | --- | ---: | ---: | ---: |
| Stored | MoonGzIndex | 229,604 | 41.91 | 4.78 |
| Stored | indexed_gzip 1.10.3 | 262,341 | 47.91 | 46.66 |
| Dynamic | MoonGzIndex | 229,604 | 93.28 | 4.14 |
| Dynamic | indexed_gzip 1.10.3 | 262,341 | 67.04 | 56.09 |

### Compare with an earlier MoonGzIndex version

Run with Python 3.12, Node.js 24 and MoonBit.

~~~sh
python tools/benchmark.py
~~~

For a same-machine comparison against v0.3.0, compile the baseline in a separate checkout, then pass its compiled JS to the current benchmark.

~~~sh
git clone --branch v0.3.0 --depth 1 https://github.com/Rz-coder8848/MoonGzIndex.git ../moongzindex-baseline
cd ../moongzindex-baseline
moon build --release --target js
cd -
python tools/benchmark.py --baseline ../moongzindex-baseline/_build/js/release/build/cmd/gzindex/gzindex.js
~~~

Both versions were compiled in release mode. The table reports medians from five alternating runs per version on Windows, Ryzen 7 8845H, Node.js 24.21.0 and Python 3.12.4. CLI startup is included. Each indexed read returns 2 KiB near the end of the file.

| Workload | v0.3.0 build | v0.3.1 build | v0.3.0 indexed read | v0.3.1 indexed read |
| --- | ---: | ---: | ---: | ---: |
| Stored DEFLATE, 8,388,608 uncompressed bytes | 2743.0 ms | 608.9 ms | 326.8 ms | 149.8 ms |
| Dynamic Huffman, 8,010,000 uncompressed bytes | 1093.5 ms | 588.6 ms | 184.0 ms | 145.3 ms |

Both versions produced identical sidecars and expected byte slices for these fixtures. These figures describe the two deterministic workloads and vary with source layout, storage and machine.
