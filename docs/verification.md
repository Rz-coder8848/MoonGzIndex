# Verification plan

The checkpoint experiment is reproducible through the commands in the README. The remaining cases are release acceptance tests.

| Case | Expected result |
| --- | --- |
| Stored, fixed and dynamic blocks | Full output and slices match independently decompressed bytes |
| Unaligned checkpoint followed by a stored block | Restoring the original bit phase keeps stored alignment correct |
| Restart with a distance of 32,768 bytes | Back-reference uses the complete saved window |
| Read around a checkpoint or across members | Exact bytes, including empty members and history reset |
| Logical offset above 4 GiB | Correct global range and member ISIZE handling |
| Empty read, EOF, oversized interval and overflowing input | Defined result or structured range error |
| Bad headers, truncation, wrong CRC32 or ISIZE | Build or explicit full verification rejects the input |
| Stale, truncated or oversized sidecar | Load rejects invalid offsets or metadata before allocating from untrusted sizes |
| Interrupted index write | Previous complete sidecar remains usable |
| Fresh process and CLI binary output | Saved sidecar works after reopening, with diagnostics separate from the bytes |
| Fixed-seed random ranges | Output equals slices of independently decompressed input |
| Indexed versus sequential reads | Report construction cost, index size, work per query and observed latency |

Before release, run checking, building and tests on the supported Windows and Linux native targets. Reproduce the demo from the published package and document constraints and reference licensing.
