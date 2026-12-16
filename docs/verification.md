# Verification

Run the check, build and test commands in the README. CI covers Linux and Windows for Wasm GC and the Node.js CLI. Linux also runs the native library tests, including an opt-in 4 GiB boundary test in release mode.

| Area | Reproducible check |
| --- | --- |
| Core range reads | Compare byte slices across members and within single stored, fixed and dynamic DEFLATE streams |
| Checkpoint restoration | Resume a fixed block using history and correctly align a following stored block |
| Full sidecar verification | Detect stale history in a valid replacement gzip with identical size and identical sampled regions |
| Saved indexes | Build and reopen across processes, reject malformed sidecars and detect a source mismatch |
| Positioned I/O | Assert that reopening and reading a late checkpoint skips the source prefix |
| Large logical range | Read across 4 GiB in a 4,097-member concatenated file and check the bytes on both sides |
| Input errors | Reject invalid ranges, bad CRCs, truncation, and a sidecar with a bad checksum |
| Bounded output | Stream across output chunks and members, handle sink failures, and clamp 64-bit lengths at EOF |
| Header and window boundaries | Reject an invalid header CRC and resume a distance-32,768 back-reference from a saved checkpoint |
| CLI behavior | Keep binary bytes on stdout and preserve the previous sidecar after a failed build |

## CLI benchmark

Run the following with Python 3.12, Node.js 24 and MoonBit.

~~~sh
python tools/benchmark.py
~~~

In the v0.1.0 baseline on a Windows development machine with Node.js 24.21.0, the fixture was an 8 MiB deterministic stored gzip. Building the index took about 3.00 s and produced a 229,604-byte sidecar. Over five separate process invocations per mode, the median time to read 2 KiB near the end was 3.15 s without a saved index and 0.346 s with it. Both measurements include Node.js startup. The no-sidecar command validates and indexes the source before serving the range. The benchmark measures these two CLI paths on the fixture, and timings depend on machine and block layout.
