///|
priv struct Member {
  compressed_start : Int32
  original_start : Int64
}

///|
/// A reusable in-memory index over a validated gzip byte buffer.
struct Index {
  source : Bytes
  members : Array[Member]
  size : Int64
}

///|
#derive(Debug)
pub suberror IndexError {
  NegativeRange
  OffsetPastEnd(Int64, Int64)
  Truncated
  SizeOverflow
}

///|
let chunk_size : Int32 = 32768

///|
/// Scan gzip members and index the start of each nonempty member.
/// The decoder checks each member's CRC32 and ISIZE during this scan.
pub fn build_index(source : Bytes) -> Index raise {
  guard source.length() > 0 else { raise IndexError::Truncated }
  let members = []
  let scratch = FixedArray::make(chunk_size, b'\x00')
  let decoder = @gzip.Decoder()
  let mut compressed = 0
  let mut original = 0L
  while compressed < source.length() {
    let compressed_start = compressed
    let original_start = original
    decoder.reset()
    while true {
      let step = decoder.step(source[compressed:], scratch.mut_view())
      compressed += step.consumed
      let produced = step.produced.to_int64()
      guard produced <= 9223372036854775807L - original else {
        raise IndexError::SizeOverflow
      }
      original += produced
      if decoder.is_finished() {
        break
      }
      guard step.consumed > 0 || step.produced > 0 else {
        raise IndexError::Truncated
      }
    }
    if original > original_start {
      members.push({ compressed_start, original_start, })
    }
  }
  { source, members, size: original, }
}

///|
pub fn Index::uncompressed_size(self : Index) -> Int64 {
  self.size
}

///|
fn Index::member_at(self : Index, offset : Int64) -> Member {
  let mut low = 0
  let mut high = self.members.length()
  while low < high {
    let mid = low + (high - low) / 2
    if self.members[mid].original_start <= offset {
      low = mid + 1
    } else {
      high = mid
    }
  }
  self.members[low - 1]
}

///|
/// Read up to length bytes starting at an uncompressed byte offset.
/// A range reaching beyond EOF returns the remaining bytes.
pub fn Index::read_range(
  self : Index,
  offset : Int64,
  length : Int32,
) -> Bytes raise {
  guard offset >= 0L && length >= 0 else { raise IndexError::NegativeRange }
  guard offset <= self.size else {
    raise IndexError::OffsetPastEnd(offset, self.size)
  }
  let available = self.size - offset
  let count = if available < length.to_int64() {
    available.to_int()
  } else {
    length
  }
  if count == 0 {
    return b""
  }
  let point = self.member_at(offset)
  let scratch = FixedArray::make(chunk_size, b'\x00')
  let output = FixedArray::make(count, b'\x00')
  let decoder = @gzip.Decoder()
  let mut compressed = point.compressed_start
  let mut skipped = offset - point.original_start
  let mut written = 0
  while written < count {
    let step = decoder.step(self.source[compressed:], scratch.mut_view())
    compressed += step.consumed
    let skip = if skipped >= step.produced.to_int64() {
      step.produced
    } else {
      skipped.to_int()
    }
    skipped -= skip.to_int64()
    let take = (step.produced - skip).min(count - written)
    scratch.blit_to(output, len=take, src_offset=skip, dst_offset=written)
    written += take
    if decoder.is_finished() {
      decoder.reset()
    } else {
      guard step.consumed > 0 || step.produced > 0 else {
        raise IndexError::Truncated
      }
    }
  }
  Bytes::makei(count, i => output[i])
}
