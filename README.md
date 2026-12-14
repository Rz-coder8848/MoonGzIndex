# MoonGzIndex

MoonBit library and CLI project for byte-range reads from existing gzip files using a reusable index.

## Try the submission version

With Node.js 24 and the MoonBit toolchain, run the following from this repository. Offset and length are measured in uncompressed bytes. The command writes binary data to stdout and errors to stderr.

```sh
moon run --target js cmd/gzindex -- read sample.gz 1024 64
python tools/test_cli.py  # generates its own fixtures
```

From MoonBit, import `Rz-coder8848/moon_gzindex`. Call `build_index(compressed_bytes)` once, then call `index.read_range(offset, length)` repeatedly. A read that reaches past EOF returns the remaining bytes. An offset beyond EOF is an error.

The initial version validates and indexes gzip member starts in memory. Repeated library reads jump directly to the selected member and can cross into following members. For a single-member gzip file, a read still decodes from the start of that member and discards bytes before the requested offset. The CLI reads the compressed file into memory and builds the index for each invocation. Fine-grained DEFLATE checkpoints, file-backed I/O and persistent sidecar indexes remain planned release work.

## DEFLATE checkpoint experiment

The repository demonstrates DEFLATE restart at a byte-aligned boundary and at bit 18 of a fixed-Huffman fixture. The latter block uses a back-reference to a byte emitted by the previous block. The tests check both correct recovery with history and failure without it. Python zlib independently verifies the fixture.

```sh
moon check --target wasm-gc --deny-warn
moon build --target wasm-gc
moon test --target wasm-gc
python tools/generate_fixture.py
git diff --exit-code -- fixture_wbtest.mbt
```

The experimental code lives in white-box tests. The bit-repacking experiment applies to the known fixed-Huffman fixture. Arbitrary restart must preserve the original bit phase because stored blocks align against the original stream.

Target uses include slicing historical log archives, repeated reads from compressed data sets with known record offsets, and previewing binary archives at selected offsets. Each starts from an existing local gzip file.

See [design](docs/design.md) for the scope and [verification plan](docs/verification.md) for the planned acceptance cases.

Licensed under Apache-2.0. See the design notes for format standards and reference projects.
