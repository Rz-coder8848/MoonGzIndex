///|
test "prefix and canonical fallback preserve the exact bit cursor" {
  let lengths = Array::makei(16, i => (i + 1).min(15))
  let table = huffman(lengths)
  for symbol, width in lengths {
    // This tree uses all-ones prefixes followed by zero, plus one
    // final 15-bit all-ones code.
    let canonical = if symbol == 15 { 32767 } else { (1 << width) - 2 }
    for skipped in 0..<8 {
      let fixture = Bytes::makei(4, byte => {
        let mut value = 0
        for bit in 0..<8 {
          let index = 8 * byte + bit - skipped
          if index >= 0 && index < width {
            value = value | (((canonical >> (width - 1 - index)) & 1) << bit)
          }
        }
        value.to_byte()
      })
      let source = Source::new(4L, (offset, len) => {
        Bytes::makei(len, i => fixture[offset.to_int() + i])
      })
      let cursor = { source, byte: 0L, bit: skipped, }
      assert_eq(table.decode(cursor), symbol)
      assert_eq(cursor.byte, ((skipped + width) / 8).to_int64())
      assert_eq(cursor.bit, (skipped + width) % 8)
    }
  }
}
