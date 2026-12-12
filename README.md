# MoonGzIndex

MoonBit library and CLI project for byte-range reads from existing gzip files using a reusable sidecar index.

## Current checkpoint prototype

The repository demonstrates DEFLATE restart at a byte-aligned boundary and at bit 18 of a fixed-Huffman fixture. The latter block uses a back-reference to a byte emitted by the previous block. The tests check both correct recovery with history and failure without it. Python zlib independently verifies the fixture.

```sh
moon check --target wasm-gc --deny-warn
moon build --target wasm-gc
moon test --target wasm-gc
python tools/generate_fixture.py
git diff --exit-code -- fixture_wbtest.mbt
```

The experimental code lives in white-box tests. The public reader API, persistent index and CLI are planned. The bit-repacking experiment applies to the known fixed-Huffman fixture. Arbitrary restart must preserve the original bit phase because stored blocks align against the original stream.

Target uses include slicing historical log archives, repeated reads from compressed data sets with known record offsets, and previewing binary archives at selected offsets. Each starts from an existing local gzip file.

See [design](docs/design.md) for the scope and [verification plan](docs/verification.md) for the planned acceptance cases.

Licensed under Apache-2.0. See the design notes for format standards and reference projects.
