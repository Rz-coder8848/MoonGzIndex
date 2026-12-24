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
  InvalidOutputLimit
  OutputLimitExceeded(Int64)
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
/// After a byte-aligned member trailer, accept zero padding before the next
/// member or EOF. The first member must still start at byte zero.
fn skip_member_padding(bits : BitReader) -> Unit raise {
  while bits.byte < bits.source.size && bits.source.at(bits.byte) == 0 {
    bits.byte += 1L
  }
}

///|
/// Build an index over a gzip buffer, validating all member trailers.
/// max_output_bytes limits total decoded bytes across all gzip members.
pub fn build_index(
  source : Bytes,
  interval? : Int64,
  max_output_bytes~ : Int64 = 9223372036854775807L,
) -> Index raise {
  build_index_from(
    source.length().to_int64(),
    fn(offset, len) {
      let start = offset.to_int()
      Bytes::makei(len, i => source[start + i])
    },
    interval?,
    max_output_bytes~,
  )
}

///|
/// Build over an exact positioned reader. Keep the source open and immutable
/// for the lifetime of the index. The callback must return exactly len bytes.
pub fn build_index_from(
  size : Int64,
  fetch : (Int64, Int32) -> Bytes raise,
  interval? : Int64,
  max_output_bytes~ : Int64 = 9223372036854775807L,
) -> Index raise {
  build_index_with_budget(
    size, fetch, interval, max_output_bytes, sidecar_limit,
  )
}

///|
fn build_index_with_budget(
  size : Int64,
  fetch : (Int64, Int32) -> Bytes raise,
  interval : Int64?,
  max_output_bytes : Int64,
  budget : Int32,
) -> Index raise {
  let mut spacing = interval.unwrap_or(1048576L)
  guard spacing > 0L else { raise IndexError::InvalidInterval }
  let source = Source::new(size, fetch)
  let points : Array[Checkpoint] = []
  let mut compacted = false
  let mut last = 0L
  let mut index_bytes = sidecar_header_bytes + sidecar_trailer_bytes
  let original = scan_members(
    source,
    max_output_bytes,
    (bits, original, window, first) => {
      if points.is_empty() ||
        (first && !compacted) ||
        original - last >= spacing {
        let cost = sidecar_record_bytes + window.filled
        while index_bytes > budget - cost {
          guard interval is None && points.length() > 1 else {
            raise IndexError::IndexTooLarge
          }
          // Keep the origin and every other checkpoint. Compact in place so
          // existing history buffers are reused and the source is scanned once.
          let count = points.length()
          for i in 1..<count {
            if i % 2 == 0 {
              points[i / 2] = points[i]
            } else {
              index_bytes -= sidecar_record_bytes + points[i].history.length()
            }
          }
          for _ in 0..<(count / 2) {
            ignore(points.pop())
          }
          last = points[points.length() - 1].original
          spacing += spacing.min(9223372036854775807L - spacing)
          compacted = true
        }
        if compacted && original - last < spacing {
          return
        }
        index_bytes += cost
        points.push({
          byte: bits.byte,
          bit: bits.bit,
          original,
          history: window.snapshot(),
        })
        last = original
      }
    },
    original => {
      if last == original {
        guard points.pop() is Some(point) else { return }
        index_bytes -= sidecar_record_bytes + point.history.length()
      }
    },
  )
  { source, points, size: original, }
}

///|
fn scan_members(
  source : Source,
  max_output_bytes : Int64,
  on_block : (BitReader, Int64, Window, Bool) -> Unit raise,
  on_member_end : (Int64) -> Unit,
) -> Int64 raise {
  guard max_output_bytes >= 0L else { raise IndexError::InvalidOutputLimit }
  guard source.size > 0L else { raise IndexError::Truncated }
  let bits = { source, byte: 0L, bit: 0, }
  let mut original = 0L
  while bits.byte < source.size {
    header(bits)
    let window = Window::new(b"")
    let member_start = original
    let mut crc = 0xffffffffU
    let emit = fn(byte) raise {
      guard original < max_output_bytes else {
        if original == 9223372036854775807L {
          raise IndexError::SizeOverflow
        }
        raise IndexError::OutputLimitExceeded(max_output_bytes)
      }
      original += 1L
      window.put(byte)
      crc = crc_byte(crc, byte)
      true
    }
    let mut first = true
    while true {
      on_block(bits, original, window, first)
      first = false
      let (final_block, _) = decode_block(bits, window, emit)
      if final_block {
        break
      }
    }
    bits.align()
    let expected_crc = read_u32(bits)
    let expected_size = read_u32(bits)
    guard expected_crc == (crc ^ 0xffffffffU) &&
      expected_size ==
      (original - member_start).reinterpret_as_uint64().to_uint() else {
      raise IndexError::InvalidTrailer
    }
    on_member_end(original)
    skip_member_padding(bits)
  }
  original
}

///|
/// Verify every gzip trailer and return the uncompressed size without building
/// an index.
pub fn verify_source(
  size : Int64,
  fetch : (Int64, Int32) -> Bytes raise,
  max_output_bytes~ : Int64 = 9223372036854775807L,
) -> Int64 raise {
  scan_members(Source::new(size, fetch), max_output_bytes, (_, _, _, _) => (), _ => {
    ()
  })
}

///|
/// Scan the source and validate the position, output offset and history of
/// every saved checkpoint. The sidecar format remains MGZI v1.
pub fn Index::verify(
  self : Index,
  max_output_bytes~ : Int64 = 9223372036854775807L,
) -> Unit raise {
  let mut next = 0
  let source = Source::new(self.source.size, self.source.fetch)
  let total = scan_members(
    source,
    max_output_bytes,
    (bits, offset, window, _) => {
      if next < self.points.length() {
        let point = self.points[next]
        guard point.byte > bits.byte ||
          (point.byte == bits.byte && point.bit >= bits.bit) else {
          raise IndexError::InvalidIndex
        }
        if point.byte == bits.byte && point.bit == bits.bit {
          guard point.original == offset && point.history == window.snapshot() else {
            raise IndexError::InvalidIndex
          }
          next += 1
        }
      }
    },
    _ => (),
  )
  guard total == self.size && next == self.points.length() else {
    raise IndexError::InvalidIndex
  }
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
fn Index::range_size(
  self : Index,
  offset : Int64,
  length : Int64,
) -> Int64 raise {
  guard offset >= 0L && length >= 0L else { raise IndexError::NegativeRange }
  guard offset <= self.size else {
    raise IndexError::OffsetPastEnd(offset, self.size)
  }
  (self.size - offset).min(length)
}

///|
fn Index::decode_range(
  self : Index,
  offset : Int64,
  count : Int64,
  sink : (Byte) -> Unit raise,
) -> Unit raise {
  if count == 0L {
    return
  }
  let point = self.checkpoint_at(offset)
  let bits = { source: self.source, byte: point.byte, bit: point.bit, }
  let mut window = Window::new(point.history)
  let mut skipped = offset - point.original
  let mut remaining = count
  let emit = fn(byte) raise {
    window.put(byte)
    if skipped > 0L {
      skipped -= 1L
    } else {
      sink(byte.to_byte())
      remaining -= 1L
    }
    remaining > 0L
  }
  while remaining > 0L {
    let (final_block, finished) = decode_block(bits, window, emit)
    if !finished {
      break
    }
    if final_block {
      bits.align()
      guard self.source.size - bits.byte >= 8L else {
        raise IndexError::Truncated
      }
      bits.byte += 8L
      skip_member_padding(bits)
      header(bits)
      window = Window::new(b"")
    }
  }
}

///|
/// Read up to length bytes at an uncompressed offset, clamping the end to EOF.
pub fn Index::read_range(
  self : Index,
  offset : Int64,
  length : Int32,
) -> Bytes raise {
  let count = self.range_size(offset, length.to_int64()).to_int()
  let out = @buffer.Buffer(capacity=count)
  self.decode_range(offset, count.to_int64(), byte => out.write_byte(byte))
  out.to_bytes()
}

///|
/// Stream a range in chunks of at most 64 KiB. Returns the total delivered.
/// A failing source or sink may leave previously delivered chunks in use.
pub fn Index::read_range_to(
  self : Index,
  offset : Int64,
  length : Int64,
  sink : (Bytes) -> Unit raise,
) -> Int64 raise {
  let count = self.range_size(offset, length)
  let capacity = count.min(65536L).to_int()
  if capacity == 0 {
    return 0L
  }
  let chunk = @buffer.Buffer(capacity~)
  self.decode_range(offset, count, byte => {
    chunk.write_byte(byte)
    if chunk.length() == capacity {
      sink(chunk.to_bytes())
      chunk.reset()
    }
  })
  if !chunk.is_empty() {
    sink(chunk.to_bytes())
  }
  count
}
