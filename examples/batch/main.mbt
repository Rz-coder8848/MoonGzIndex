///|
fn main {
  // Fixed-width records with known layout. The split is inside a record.
  let plain = Bytes::makei(8192, i => ((i / 32 + i % 32 * 3) % 251).to_byte())
  let split = 4029
  let source = @gzip.compress(plain[:split]) + @gzip.compress(plain[split:])
  try {
    let built = @gzindex.build_index(source)
    let index = @gzindex.load_index(built.to_sidecar(), source)
    let requests : Array[@gzindex.ByteRange] = [
      { offset: 4032L, length: 32, },
      { offset: 4000L, length: 48, },
      { offset: 8128L, length: 32, },
    ]
    let actual = index.read_ranges(requests[:])
    assert_eq(actual, [
      plain[4032:4064].to_owned(),
      plain[4000:4048].to_owned(),
      plain[8128:8160].to_owned(),
    ])
    println("Dataset sampling: verified three ranges in request order.")
  } catch {
    error => {
      println(error.to_string())
      panic()
    }
  }
}
