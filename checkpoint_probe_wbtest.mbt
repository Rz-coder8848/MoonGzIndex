///|
fn fixture_raw() -> BytesView {
  // The fixture has a ten-byte fixed header and an eight-byte trailer.
  fixed_checkpoint_member[10:fixed_checkpoint_member.length() - 8]
}

///|
test "fixed fixture fully decodes to four bytes" {
  assert_eq(@flate.inflate_exact(fixture_raw()), b"AAAA")
}

///|
test "resume at bit 18 with a prior-block history reference" {
  let suffix = fixed_suffix_from_bit(fixture_raw(), 18)
  assert_eq(resume_aligned(suffix[:], 0, b"A"[:], 3), b"AAA")
}

///|
test "restart requires prior history" {
  let suffix = fixed_suffix_from_bit(fixture_raw(), 18)
  let result = Ok(resume_aligned(suffix[:], 0, b""[:], 3)) catch { e => Err(e) }
  assert_true(result is Err(_))
}

///|
test "resume after a byte-aligned stored block" {
  // Stored non-final block outputs A, then a fixed final block copies A.
  let raw = b"\x00\x01\x00\xfe\xffA\x03\x02\x00"
  assert_eq(@flate.inflate_exact(raw[:]), b"AAAA")
  assert_eq(resume_aligned(raw[:], 6, b"A"[:], 3), b"AAA")
}

///|
test "checkpoint outside the stream is rejected" {
  let raw = fixture_raw()
  assert_true(
    (Ok(resume_aligned(raw, -1, b""[:], 3)) catch { e => Err(e) }) is Err(_),
  )
  assert_true(
    (Ok(resume_aligned(raw, raw.length(), b""[:], 3)) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "resumed decoding enforces the output limit" {
  let suffix = fixed_suffix_from_bit(fixture_raw(), 18)
  assert_true(
    (Ok(resume_aligned(suffix[:], 0, b"A"[:], 2)) catch { e => Err(e) })
    is Err(_),
  )
}
