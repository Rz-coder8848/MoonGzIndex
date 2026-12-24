# Design

## Delivery scope

The project provides a MoonBit API, Windows and Linux native executables, and a Node.js CLI for local, seekable RFC 1952 gzip files. Build scans once and verifies the member trailers. The sidecar stores a versioned index. Read locates a predecessor checkpoint, resumes DEFLATE and emits the requested uncompressed byte range. Info reports the index and verify performs an explicit full source check. The release scope includes concatenated members, signed 64-bit nonnegative offsets and bounded streaming I/O.

Out of scope are compression, remote transports, archive extraction, line or timestamp search, damaged-input repair, parallel decoding and third-party sidecar format compatibility.

## Checkpoint design

The reader accepts zero bytes after a member trailer, including between members. Checkpoints retain their absolute positions in the compressed file. During a full scan, the first member must start at byte zero, and any nonzero byte after padding must begin another valid member. This follows the zero-padding behavior of [Python gzip](https://docs.python.org/3/library/gzip.html).

A restart point stores the absolute compressed byte and bit position, absolute uncompressed offset and up to 32 KiB of history from the current member. At a block boundary the next block supplies its own Huffman coding information. The reader must preserve alignment relative to the original byte stream, especially when it encounters a stored block. Member transitions reset the history and advance the cumulative uncompressed position.

```mermaid
flowchart LR
  gzip["gzip file"] --> scan["Scan blocks and validate member trailers"]
  scan --> mgzi["Write MGZI checkpoints"]
  range["Uncompressed offset and length"] --> locate["Find preceding checkpoint"]
  mgzi --> locate
  locate --> resume["Restore bit position and history"]
  gzip --> resume
  resume --> output["Decode up to the end of the range"]
```

With default spacing, the builder retains the first and every other checkpoint when the 64 MiB budget fills, then doubles the spacing target for future checkpoints. Compaction reuses stored history and completes within the same scan. An explicit interval preserves the requested spacing policy and reports a capacity error. Construction decodes the full input once. Each query uses a logarithmic checkpoint lookup, then decodes the span from that checkpoint to the end of the requested range.

The target spacing guides checkpoint selection. A long block may leave a large gap. The MoonBit decoder records boundaries during the scan and restarts with the original compressed byte and bit positions. A 32 KiB circular window supplies back-references. The earlier stock inflater experiment remains in the test suite as a reference.

Build validates CRC32 and ISIZE for each member. A partial read verifies only the structures and bytes it processes. Full verification scans the source. Index loading validates version, bounds, ordering and checksum before trusting offsets. The sampled fingerprint detects common source mismatches. Explicit verification scans every member. The CLI replaces an existing sidecar only after a successful scan and sidecar write.

## References

- [RFC 1951](https://www.rfc-editor.org/rfc/rfc1951) specifies DEFLATE.
- [RFC 1952](https://www.rfc-editor.org/rfc/rfc1952) specifies gzip.
- [zlib zran.c](https://github.com/madler/zlib/blob/develop/examples/zran.c) is a design reference for access points and history restoration under the zlib license.
- [indexed_gzip](https://github.com/pauldmccarthy/indexed_gzip) is an independent behavioral and benchmark reference under the zlib license.
- [MoonBit flate](https://mooncakes.io/docs/moonbitlang/core/compress/flate) supplies the experimental decoder used by the test prototype.
