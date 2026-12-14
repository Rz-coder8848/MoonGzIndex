///|
test "arbitrary ranges match across concatenated gzip members" {
  let left = Bytes::makei(70001, i => (i % 251).to_byte())
  let right = b"\x00\xfflate member"
  let empty = @gzip.compress(b""[:])
  let source = @gzip.compress(left[:]) + empty + @gzip.compress(right[:])
  let index = @moon_gzindex.build_index(source)
  let plain = left + right
  assert_eq(index.uncompressed_size(), plain.length().to_int64())
  for i in 0..<256 {
    let offset = i * 4079 % plain.length()
    let length = i * 83 % 512
    let end = (offset + length).min(plain.length())
    assert_true(
      plain[offset:end].equal_to_bytes(
        index.read_range(offset.to_int64(), length),
      ),
    )
  }
  assert_eq(index.read_range(69999L, 5), b"\xdd\xde\x00\xffl")
  assert_eq(index.read_range(70001L, 100), right)
}

///|
test "empty member and EOF ranges" {
  let index = @moon_gzindex.build_index(@gzip.compress(b""[:]))
  assert_eq(index.uncompressed_size(), 0L)
  assert_eq(index.read_range(0L, 4), b"")
  let one = @moon_gzindex.build_index(@gzip.compress(b"A"[:]))
  assert_eq(one.read_range(1L, 2147483647), b"")
  assert_eq(one.read_range(0L, 0), b"")
  assert_true((Ok(one.read_range(2L, 1)) catch { e => Err(e) }) is Err(_))
  assert_true((Ok(one.read_range(0L, -1)) catch { e => Err(e) }) is Err(_))
}

///|
test "corrupt trailer and truncated member are rejected during indexing" {
  let valid = @gzip.compress(b"payload"[:])
  let bad = Bytes::makei(valid.length(), i => {
    if i == valid.length() - 8 {
      (valid[i].to_int() ^ 1).to_byte()
    } else {
      valid[i]
    }
  })
  let truncated = Bytes::makei(valid.length() - 1, i => valid[i])
  for data in [bad, truncated, b"", valid + b"x"] {
    assert_true(
      (Ok(@moon_gzindex.build_index(data)) catch { e => Err(e) }) is Err(_),
    )
  }
}
