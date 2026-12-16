# Changelog

## 0.2.0

- Added read_range_to for 64-bit length requests and output chunks of at most 64 KiB.
- The CLI streams binary output and checks each write. Existing MGZI v1 sidecars and the read_range API remain compatible.
- Added a self-contained demo and regression fixtures for maximum DEFLATE history distance, gzip optional fields and header CRC, and errors from output callbacks.

## 0.1.0

- Added block-aligned seeking within existing gzip streams, persistent sidecar indexes, concatenated gzip support, and a file-backed Node.js CLI.
