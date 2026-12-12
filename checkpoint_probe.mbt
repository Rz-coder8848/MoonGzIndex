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
