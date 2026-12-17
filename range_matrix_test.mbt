///|
fn matrix_payload(length : Int32, salt : Int32) -> Bytes {
  Bytes::makei(length, i => {
    let value = if i % 113 < 100 { i % 11 } else { i * 17 }
    ((value + salt) & 255).to_byte()
  })
}

///|
test "10000 saved-index ranges match independent gzip fixtures" {
  let fixtures = [
    ("stored", matrix_stored, matrix_payload(1537, 17)),
    ("fixed", matrix_fixed, matrix_payload(4099, 71)),
    ("dynamic", matrix_dynamic, matrix_payload(4611, 95)),
    (
      "concatenated",
      matrix_concatenated,
      matrix_payload(2001, 13) + matrix_payload(3029, 88),
    ),
  ]
  let mut seed = 20261217U
  for fixture in fixtures {
    let (name, encoded, expected) = fixture
    let compressed = @base64.decode(encoded, ignore_whitespace=true)
    let built = @moon_gzindex.build_index(compressed, interval=128L)
    let restored = @moon_gzindex.load_index(built.to_sidecar(), compressed)
    assert_eq(restored.uncompressed_size(), expected.length().to_int64())
    assert_true(restored.checkpoint_count() > 1)
    for query in 0..<2500 {
      seed = seed ^ (seed << 13)
      seed = seed ^ (seed >> 17)
      seed = seed ^ (seed << 5)
      // Include regular requests at both ends and across a member boundary.
      let offset = match query % 31 {
        0 => 0
        1 => expected.length()
        2 => (expected.length() - 1).max(0)
        3 if name == "concatenated" => 2000
        _ =>
          (seed % (expected.length() + 1).reinterpret_as_uint()).reinterpret_as_int()
      }
      let length = if query % 31 == 3 {
        64
      } else {
        ((seed >> 16) % 257U).reinterpret_as_int()
      }
      let end = (offset + length).min(expected.length())
      let actual = restored.read_range(offset.to_int64(), length)
      guard expected[offset:end].equal_to_bytes(actual) else {
        fail(
          "range mismatch for \{name}, query \{query}, offset \{offset}, length \{length}",
        )
      }
    }
  }
}
