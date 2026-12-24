///|
fn main {
  let mut seed = 71231U
  let plain = Bytes::makei(900000, _ => {
    seed = seed ^ (seed << 13)
    seed = seed ^ (seed >> 17)
    seed = seed ^ (seed << 5)
    seed.to_byte()
  })
  let source = @gzip.compress(plain[:], fast_store=true)
  try {
    let built = @gzindex.build_index(source, interval=65536L)
    let mut first_read = None
    let mut minimum_offset = source.length().to_int64()
    let mut requested = 0L
    let index = @gzindex.load_index_from(
      built.to_sidecar(),
      source.length().to_int64(),
      fn(offset, length) {
        if first_read is None {
          first_read = Some(offset)
        }
        if offset < minimum_offset {
          minimum_offset = offset
        }
        requested += length.to_int64()
        Bytes::makei(length, i => source[offset.to_int() + i])
      },
    )
    // Loading the sidecar also samples the source. Count only query I/O.
    first_read = None
    minimum_offset = source.length().to_int64()
    requested = 0L
    let actual = index.read_range(820000L, 500)
    assert_true(plain[820000:820500].equal_to_bytes(actual))
    assert_true(minimum_offset > 700000L)
    assert_true(requested > 0L)
    let first = first_read.unwrap()
    println("  Query offset=820000 length=500")
    println("  First compressed read=\{first} minimum offset=\{minimum_offset}")
    println("  Compressed bytes requested=\{requested}")
    println("  Prefix skipped and bytes match: PASS")
  } catch {
    _ => panic()
  }
}
