# Changelog

## 0.11.1

- Read and info support `--verify-on-load` to validate the stream and every saved checkpoint before output, including when sampled fingerprints miss a changed history window. Each strict query scans the full source and respects `--max-output`.
- The Node.js CLI opens gzip and index inputs with nonblocking reads on POSIX. Both CLIs report common failures once and omit compiler locations.
- Aligned help indentation and release text line endings. Documented platform requirements for publishing new files.

## 0.11.0

- Default builds coarsen checkpoints during the original scan when the 64 MiB MGZI v1 budget fills. Explicit intervals still report a capacity error with recovery instructions.
- Added release acceptance checks for a single gzip member beyond 4 GiB, Native and JS sidecar interoperability, and public upstream gzip archives.

## 0.10.0

- Added native Windows x64 and Linux x64 executables with the same four commands and MGZI v1 sidecar format as the Node.js CLI.
- Added release-bundle smoke tests and a reproducible comparison with indexed_gzip on stored and dynamic gzip samples.

## 0.9.4

- Accept zero padding between gzip members and after the final trailer during build, range reads and full verification.
- Added Python gzip cross-checks for persisted indexes across padding and error cases for invalid headers, trailers and trailing bytes.

## 0.9.3

- Added a Chinese quick start and self-contained, byte-verified examples for log extraction, compressed dataset sampling, and binary archive preview.
- The precompiled CLI ZIP includes a demo that runs with Node.js and Python. CI runs the extracted demo and the MoonBit batch example.

## 0.9.2

- Added an in-process matrix of 10,000 range comparisons on saved indexes for independent gzip fixtures. It covers stored, fixed Huffman, dynamic Huffman, and concatenated streams in the regular test suite.

## 0.9.1

- Repeated packaging with identical inputs produces identical ZIP bytes. CI checks this and smoke-tests the extracted bundle on Windows and Linux.
- GitHub releases use the artifact tested by Linux CI and include a downloadable SHA-256 checksum.

## 0.9.0

- Added --index PATH to build, read, info and verify, so a sidecar can live outside the gzip directory.
- Custom builds create a new index without overwriting an existing file. An explicit query path must exist and takes precedence over the colocated index.
- Added separate-directory and no-clobber regressions. The default colocated index and MGZI v1 format remain compatible.

## 0.8.0

- Added --require-index on read and info to reject queries when a sidecar is missing.
- Added --max-output to read and info for temporary index builds. A present sidecar is reused, and an invalid sidecar still fails.
- Added tests for strict reuse, bounded fallback, option validation and compatibility with file export.

## 0.7.0

- Added optional uncompressed-byte budgets for index builds and full verification. CLI build and verify expose the same limit through --max-output.
- Added exact-limit, empty-member, early-stop and existing-sidecar preservation coverage. The MGZI v1 format is unchanged.

## 0.6.1

- Added a seeded independent gzip corpus covering 24 inputs, 192 range comparisons, and six invalid files.
- The same corpus runs on Windows and Linux. Failures can retain the compressed fixture and sidecar for reproduction.

## 0.6.0

- Added Index::stats and info FILE --json to report checkpoint density, saved history, encoded sidecar size and the longest uncompressed checkpoint span.
- Added independent comparisons against the binary MGZI sidecar and measured a checkpoint-spacing tradeoff. Default text output and the sidecar format remain compatible.

## 0.5.0

- Added ByteRange and Index::read_ranges. Overlapping and adjacent requests share a decode, and results retain request order.
- Added a cross-member batch example and an instrumented test that compares compressed bytes requested against separate reads. The sidecar format is unchanged.

## 0.4.0

- Added read --output for binary file export. Output is staged and committed only after successful decoding and flushing, without replacing existing files.
- Added downloadable Node.js CLI bundles and a packaging script that tests the extracted JavaScript entry point.

## 0.3.1

- Decode stored blocks with byte-wise input reads and resolve short Huffman codes through a nine-bit lookup table.
- Preserve exact DEFLATE bit positions and the MGZI v1 format. Added regression coverage for all starting bit positions and canonical Huffman fallback through 15 bits.
- Added matched stored and dynamic gzip workloads to the reproducible benchmark.

## 0.3.0

- The verify command now checks each checkpoint in an existing sidecar against the gzip block layout and decoded history.
- Added Index::verify and verify_source library entry points. The MGZI v1 format stays compatible with earlier releases.
- Added a regression case where a valid replacement gzip passes all sampled fingerprint checks but changes checkpoint history.

## 0.2.0

- Added read_range_to for 64-bit length requests and output chunks of at most 64 KiB.
- The CLI streams binary output and checks each write. Existing MGZI v1 sidecars and the read_range API remain compatible.
- Added a self-contained demo and regression fixtures for maximum DEFLATE history distance, gzip optional fields and header CRC, and errors from output callbacks.

## 0.1.0

- Added block-aligned seeking within existing gzip streams, persistent sidecar indexes, concatenated gzip support, and a file-backed Node.js CLI.
