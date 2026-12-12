# Design

## Delivery scope

The intended delivery is a MoonBit API and native CLI for local, seekable RFC 1952 gzip files. Build scans once and verifies the member trailers. The sidecar stores a versioned index. Read locates a predecessor checkpoint, resumes DEFLATE and emits the requested uncompressed byte range. Info reports the index and verify performs an explicit full source check. The release scope includes concatenated members, signed 64-bit nonnegative offsets and bounded streaming I/O.

Out of scope are compression, remote transports, archive extraction, line or timestamp search, damaged-input repair, parallel decoding and third-party sidecar format compatibility.

## Checkpoint design

A restart point records member identity, absolute compressed byte and bit position, absolute uncompressed offset and up to 32 KiB of history from that member. At a block boundary the next block supplies its own Huffman coding information. The reader must preserve alignment relative to the original byte stream, especially when it encounters a stored block. Member transitions reset the history and advance the cumulative uncompressed position.

The target spacing guides checkpoint selection. A long block may leave a large gap. The design needs both an inflater that can report block boundaries during scanning and a bit reader that accepts the original position during restart. The stock flate API experiments verify dictionary-based recovery. The prototype cannot enumerate boundaries and repacking the fixture does not solve general alignment. Full implementation will need an adapter exposing those capabilities or a dedicated MoonBit decoder.

Build validates CRC32 and ISIZE for each member. A partial read verifies only the structures and bytes it processes. Full verification scans the source. Index loading will validate version, bounds, ordering and checksum before trusting offsets. Source identity checks will distinguish fast mismatch detection from full-source verification. The builder must preserve a previous valid index on failure.

## References

- [RFC 1951](https://www.rfc-editor.org/rfc/rfc1951) specifies DEFLATE.
- [RFC 1952](https://www.rfc-editor.org/rfc/rfc1952) specifies gzip.
- [zlib zran.c](https://github.com/madler/zlib/blob/develop/examples/zran.c) is a design reference for access points and history restoration under the zlib license.
- [indexed_gzip](https://github.com/pauldmccarthy/indexed_gzip) is an independent behavioral and benchmark reference under the zlib license.
- [MoonBit flate](https://mooncakes.io/docs/moonbitlang/core/compress/flate) supplies the experimental decoder used by the test prototype.
