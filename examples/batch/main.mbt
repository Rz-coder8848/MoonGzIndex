///|
fn main {
  let first = @gzip.compress(b"0123456789"[:])
  let second = @gzip.compress(b"abcdefghij"[:])
  try {
    let index = @gzindex.build_index(first + second)
    let ranges : Array[@gzindex.ByteRange] = [
      { offset: 9L, length: 4, },
      { offset: 7L, length: 4, },
      { offset: 18L, length: 8, },
    ]
    let result = index.read_ranges(ranges[:])
    assert_eq(result, [b"9abc", b"789a", b"ij"])
    println("Batch returned three expected byte ranges in request order.")
  } catch {
    error => {
      println(error.to_string())
      panic()
    }
  }
}
