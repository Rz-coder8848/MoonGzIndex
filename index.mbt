///|
priv struct Source {
  size : Int64
  fetch : (Int64, Int32) -> Bytes raise
  mut cache_start : Int64
  mut cache : Bytes
}

///|
fn Source::new(size : Int64, fetch : (Int64, Int32) -> Bytes raise) -> Source {
  { size, fetch, cache_start: 0L, cache: b"", }
}

///|
fn Source::at(self : Source, pos : Int64) -> Int32 raise {
  guard pos >= 0L && pos < self.size else { raise IndexError::Truncated }
  if pos < self.cache_start ||
    pos - self.cache_start >= self.cache.length().to_int64() {
    let length = (self.size - pos).min(65536L).to_int()
    let fresh = (self.fetch)(pos, length)
    guard fresh.length() == length else { raise IndexError::Truncated }
    self.cache = fresh
    self.cache_start = pos
  }
  self.cache[(pos - self.cache_start).to_int()].to_int()
}

///|
priv struct Checkpoint {
  byte : Int64
  bit : Int32
  original : Int64
  history : Bytes
}

///|
struct Index {
  source : Source
  points : Array[Checkpoint]
  size : Int64
}

///|
#derive(Debug)
pub suberror IndexError {
  NegativeRange
  OffsetPastEnd(Int64, Int64)
  Truncated
  SizeOverflow
  InvalidHeader
  InvalidDeflate
  InvalidTrailer
  InvalidInterval
  IndexTooLarge
  InvalidIndex
  SourceMismatch
}

///|
let crc_table : FixedArray[UInt32] = FixedArray::makei(256, i => {
  let mut crc = i.reinterpret_as_uint()
  for _ in 0..<8 {
    crc = if (crc & 1U) == 0U { crc >> 1 } else { (crc >> 1) ^ 0xedb88320U }
  }
  crc
})

///|
fn crc_byte(crc : UInt32, byte : Int32) -> UInt32 {
  (crc >> 8) ^
  crc_table[((crc ^ byte.reinterpret_as_uint()) & 255U).reinterpret_as_int()]
}

///|
fn header(bits : BitReader) -> Unit raise {
  let mut crc = 0xffffffffU
  let next = fn() raise {
    let byte = bits.read(8)
    crc = crc_byte(crc, byte)
    byte
  }
  guard next() == 31 && next() == 139 && next() == 8 else {
    raise IndexError::InvalidHeader
  }
  let flags = next()
  guard (flags & 224) == 0 else { raise IndexError::InvalidHeader }
  for _ in 0..<6 {
    ignore(next())
  }
  if (flags & 4) != 0 {
    let count = next() | (next() << 8)
    for _ in 0..<count {
      ignore(next())
    }
  }
  for flag in [8, 16] {
    if (flags & flag) != 0 {
      while next() != 0 {

      }
    }
  }
  if (flags & 2) != 0 {
    guard bits.read(16) == ((crc ^ 0xffffffffU) & 65535U).reinterpret_as_int() else {
      raise IndexError::InvalidHeader
    }
  }
}

///|
fn read_u32(bits : BitReader) -> UInt32 raise {
  let low = bits.read(16).reinterpret_as_uint()
  low | (bits.read(16).reinterpret_as_uint() << 16)
}

///|
/// Build an index over a gzip buffer, validating all member trailers.
pub fn build_index(source : Bytes, interval~ : Int64 = 1048576L) -> Index raise {
  build_index_from(
    source.length().to_int64(),
    fn(offset, len) {
      let start = offset.to_int()
      Bytes::makei(len, i => source[start + i])
    },
    interval~,
  )
}

///|
/// Build over an exact positioned reader. Keep the source open and immutable
/// for the lifetime of the index. The callback must return exactly len bytes.
pub fn build_index_from(
  size : Int64,
  fetch : (Int64, Int32) -> Bytes raise,
  interval~ : Int64 = 1048576L,
) -> Index raise {
  guard interval > 0L else { raise IndexError::InvalidInterval }
  guard size > 0L else { raise IndexError::Truncated }
  let source = Source::new(size, fetch)
  let bits = { source, byte: 0L, bit: 0, }
  let points = []
  let mut original = 0L
  let mut index_bytes = 36
  while bits.byte < size {
    header(bits)
    let window = Window::new(b"")
    let start = original
    let mut last = original
    let mut crc = 0xffffffffU
    let emit = fn(byte) raise {
      guard original < 9223372036854775807L else {
        raise IndexError::SizeOverflow
      }
      original += 1L
      window.put(byte)
      crc = crc_byte(crc, byte)
      true
    }
    let mut added = false
    while true {
      if !added || original - last >= interval {
        guard index_bytes <= sidecar_limit - 24 - window.filled else {
          raise IndexError::IndexTooLarge
        }
        index_bytes += 24 + window.filled
        points.push({
          byte: bits.byte,
          bit: bits.bit,
          original,
          history: window.snapshot(),
        })
        last = original
        added = true
      }
      let (final_block, _) = decode_block(bits, window, emit)
      if final_block {
        break
      }
    }
    if last == original {
      if points.pop() is Some(point) {
        index_bytes -= 24 + point.history.length()
      }
    }
    bits.align()
    let expected_crc = read_u32(bits)
    let expected_size = read_u32(bits)
    guard expected_crc == (crc ^ 0xffffffffU) &&
      expected_size == (original - start).reinterpret_as_uint64().to_uint() else {
      raise IndexError::InvalidTrailer
    }
  }
  { source, points, size: original, }
}

///|
pub fn Index::uncompressed_size(self : Index) -> Int64 {
  self.size
}

///|
pub fn Index::checkpoint_count(self : Index) -> Int32 {
  self.points.length()
}

///|
fn Index::checkpoint_at(self : Index, offset : Int64) -> Checkpoint {
  let mut low = 0
  let mut high = self.points.length()
  while low < high {
    let mid = low + (high - low) / 2
    if self.points[mid].original <= offset {
      low = mid + 1
    } else {
      high = mid
    }
  }
  self.points[low - 1]
}

///|
/// Read up to length bytes at an uncompressed offset, clamping the end to EOF.
pub fn Index::read_range(
  self : Index,
  offset : Int64,
  length : Int32,
) -> Bytes raise {
  guard offset >= 0L && length >= 0 else { raise IndexError::NegativeRange }
  guard offset <= self.size else {
    raise IndexError::OffsetPastEnd(offset, self.size)
  }
  let count = (self.size - offset).min(length.to_int64()).to_int()
  if count == 0 {
    return b""
  }
  let point = self.checkpoint_at(offset)
  let bits = { source: self.source, byte: point.byte, bit: point.bit, }
  let mut window = Window::new(point.history)
  let output = FixedArray::make(count, b'\x00')
  let mut skipped = offset - point.original
  let mut written = 0
  let emit = fn(byte) raise {
    guard written < count else { raise IndexError::InvalidIndex }
    window.put(byte)
    if skipped > 0L {
      skipped -= 1L
    } else {
      output[written] = byte.to_byte()
      written += 1
    }
    written < count
  }
  while written < count {
    let (final_block, finished) = decode_block(bits, window, emit)
    if !finished {
      break
    }
    if final_block {
      bits.align()
      bits.byte += 8L
      header(bits)
      window = Window::new(b"")
    }
  }
  Bytes::makei(count, i => output[i])
}
