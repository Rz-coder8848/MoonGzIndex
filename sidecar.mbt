///|
let signature : Bytes = b"MGZI\x01\x00\x00\x00"

///|
let sidecar_limit : Int32 = 64 * 1024 * 1024

///|
let sidecar_header_bytes : Int32 = 32

///|
let sidecar_record_bytes : Int32 = 24

///|
let sidecar_trailer_bytes : Int32 = 4

///|
fn checksum(bytes : BytesView, initial~ : UInt32 = 0xffffffffU) -> UInt32 {
  let mut crc = initial
  for byte in bytes {
    crc = crc_byte(crc, byte.to_int())
  }
  crc
}

///|
fn source_sample(source : Source) -> UInt32 raise {
  let length = source.size.min(4096L).to_int()
  let tail = source.size - length.to_int64()
  let mut crc = 0xffffffffU
  for offset in [0L, tail / 2L, tail] {
    let data = (source.fetch)(offset, length)
    guard data.length() == length else { raise IndexError::Truncated }
    crc = checksum(data[:], initial=crc)
  }
  crc ^ 0xffffffffU
}

///|
/// Encode a versioned sidecar. Format and source fingerprint are documented
/// in docs/index-format.md.
pub fn Index::to_sidecar(self : Index) -> Bytes raise {
  let out = @buffer.Buffer()
  out.write_bytesview(signature[:])
  out.write_int64_le(self.source.size)
  out.write_int64_le(self.size)
  out.write_uint_le(source_sample(self.source))
  out.write_int_le(self.points.length())
  for point in self.points {
    guard out.length() <=
      sidecar_limit -
      sidecar_record_bytes -
      sidecar_trailer_bytes -
      point.history.length() else {
      raise IndexError::IndexTooLarge
    }
    out.write_int64_le(point.byte)
    out.write_int64_le(point.original)
    out.write_int_le(point.bit)
    out.write_int_le(point.history.length())
    out.write_bytesview(point.history[:])
  }
  let payload = out.to_bytes()
  out.write_uint_le(checksum(payload[:]) ^ 0xffffffffU)
  out.to_bytes()
}

///|
fn read_i64(bits : BitReader) -> Int64 raise {
  let lower = read_u32(bits).to_uint64()
  let upper = read_u32(bits).to_uint64()
  (lower | (upper << 32)).reinterpret_as_int64()
}

///|
/// Open a sidecar against an immutable, exact positioned reader.
pub fn load_index_from(
  sidecar : Bytes,
  size : Int64,
  fetch : (Int64, Int32) -> Bytes raise,
) -> Index raise {
  guard sidecar.length() >= sidecar_header_bytes + sidecar_trailer_bytes &&
    sidecar.length() <= sidecar_limit else {
    raise IndexError::InvalidIndex
  }
  let encoded = Source::new(sidecar.length().to_int64(), fn(offset, len) {
    let start = offset.to_int()
    Bytes::makei(len, i => sidecar[start + i])
  })
  let end = sidecar.length() - sidecar_trailer_bytes
  let trailer = { source: encoded, byte: end.to_int64(), bit: 0, }
  guard read_u32(trailer) == (checksum(sidecar[:end]) ^ 0xffffffffU) else {
    raise IndexError::InvalidIndex
  }
  let bits = { source: encoded, byte: 0L, bit: 0, }
  for byte in signature {
    guard bits.read(8) == byte.to_int() else { raise IndexError::InvalidIndex }
  }
  let source_size = read_i64(bits)
  let original_size = read_i64(bits)
  let sample = read_u32(bits)
  let count = read_u32(bits).reinterpret_as_int()
  guard size > 0L && size == source_size else {
    raise IndexError::SourceMismatch
  }
  guard original_size >= 0L &&
    count >= 0 &&
    count <= (end - sidecar_header_bytes) / sidecar_record_bytes &&
    (count == 0) == (original_size == 0L) else {
    raise IndexError::InvalidIndex
  }
  let source = Source::new(size, fetch)
  guard source_sample(source) == sample else {
    raise IndexError::SourceMismatch
  }
  let points = []
  let mut last_byte = -1L
  let mut last_bit = 0
  let mut last_original = -1L
  for i in 0..<count {
    guard end.to_int64() - bits.byte >= sidecar_record_bytes.to_int64() else {
      raise IndexError::InvalidIndex
    }
    let byte = read_i64(bits)
    let original = read_i64(bits)
    let bit = read_u32(bits).reinterpret_as_int()
    let length = read_u32(bits).reinterpret_as_int()
    guard byte >= 10L &&
      byte < size &&
      bit >= 0 &&
      bit < 8 &&
      (byte > last_byte || (byte == last_byte && bit > last_bit)) &&
      original > last_original &&
      original < original_size &&
      length >= 0 &&
      length <= 32768 &&
      length.to_int64() <= original &&
      length.to_int64() <= end.to_int64() - bits.byte &&
      (i != 0 || (original == 0L && length == 0 && bit == 0)) else {
      raise IndexError::InvalidIndex
    }
    let start = bits.byte.to_int()
    let history = Bytes::makei(length, i => sidecar[start + i])
    bits.byte += length.to_int64()
    points.push({ byte, bit, original, history, })
    last_byte = byte
    last_bit = bit
    last_original = original
  }
  guard bits.byte == end.to_int64() else { raise IndexError::InvalidIndex }
  { source, points, size: original_size, }
}

///|
pub fn load_index(sidecar : Bytes, source : Bytes) -> Index raise {
  load_index_from(sidecar, source.length().to_int64(), fn(offset, len) {
    let start = offset.to_int()
    Bytes::makei(len, i => source[start + i])
  })
}
