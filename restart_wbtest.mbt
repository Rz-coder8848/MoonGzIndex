///|
fn resume_aligned(
  raw : BytesView,
  compressed_offset : Int32,
  history : BytesView,
  max_output : Int32,
) -> Bytes raise {
  guard compressed_offset >= 0 && compressed_offset < raw.length() else {
    fail("checkpoint outside the compressed stream")
  }
  @flate.inflate_exact(
    raw[compressed_offset:],
    dictionary=history,
    max_output_bytes=max_output,
  )
}

///|
/// Repack a known fixed-Huffman suffix for the feasibility experiment.
/// A stored block would require its original bit alignment.
fn fixed_suffix_from_bit(raw : BytesView, bit_offset : Int32) -> Bytes {
  let start = bit_offset / 8
  let shift = bit_offset % 8
  Bytes::makei(raw.length() - start, fn(i) {
    let current = raw[start + i].to_int()
    let next = if start + i + 1 < raw.length() {
      raw[start + i + 1].to_int()
    } else {
      0
    }
    ((current >> shift) | (next << (8 - shift))).to_byte()
  })
}
