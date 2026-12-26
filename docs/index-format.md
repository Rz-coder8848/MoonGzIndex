# MGZI sidecar v1

All integers use little-endian byte order. Offsets and lengths must be nonnegative. The sidecar size limit is 64 MiB.

| Field | Width in bytes | Meaning |
| --- | ---: | --- |
| Magic and version | 8 | Hex 4d 47 5a 49 01 00 00 00 |
| Source size | 8 | Compressed file size |
| Original size | 8 | Total uncompressed bytes |
| Source sample CRC32 | 4 | CRC of concatenated head, middle and tail samples |
| Checkpoint count | 4 | Number of records |
| Records | Variable | Checkpoints in ascending original offset order |
| Sidecar CRC32 | 4 | CRC of all preceding sidecar bytes |

Each sample has length min(4096, source size). If the tail starts at S, the other samples start at 0 and floor(S / 2). Small files may have overlapping samples.

| Record field | Width in bytes | Meaning |
| --- | ---: | --- |
| Compressed byte offset | 8 | Byte containing the next block header |
| Original byte offset | 8 | Cumulative bytes decoded before that block |
| Bit position | 4 | Offset from the low bit, from 0 to 7 |
| History length | 4 | At most 32,768 bytes |
| History | Variable | Previous bytes in the same member, oldest first |

CLI users can run read or info with `--verify-on-load` to perform full verification before output. The loader checks checksums and record ordering, lengths and bounds. The sampled fingerprint detects common accidental mismatches and can miss changes outside those samples. Full verification replays the gzip and checks all recorded checkpoints against the actual decoded block positions, original offsets and history. It also validates every member trailer. A source change that preserves all checkpoint state can still be compatible with the index. The format does not store a cryptographic whole-file digest. Use trusted sidecars, keep source files immutable during reads and rebuild the sidecar after a source change.

The CLI flushes a temporary file before renaming it into place. A failed source scan leaves an existing sidecar intact.
