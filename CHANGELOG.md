# Changelog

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
