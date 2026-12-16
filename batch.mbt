///|
/// An uncompressed byte range. The end is clamped to EOF on read.
pub(all) struct ByteRange {
  offset : Int64
  length : Int32
}

///|
priv struct PlannedRange {
  slot : Int32
  start : Int64
  end : Int64
}

///|
/// Return ranges in input order. Adjacent or overlapping ranges share a
/// decode when their combined span fits into one Bytes result.
pub fn Index::read_ranges(
  self : Index,
  ranges : ArrayView[ByteRange],
) -> Array[Bytes] raise {
  let planned : Array[PlannedRange] = []
  let result = Array::make(ranges.length(), b"")
  // Validate the entire batch before consulting the positioned source.
  for slot, range in ranges {
    let count = self.range_size(range.offset, range.length.to_int64())
    if count > 0L {
      planned.push({ slot, start: range.offset, end: range.offset + count, })
    }
  }
  planned.sort_by_key(range => range.start)
  let mut first = 0
  while first < planned.length() {
    let start = planned[first].start
    let mut end = planned[first].end
    let mut after = first + 1
    while after < planned.length() {
      let item = planned[after]
      let candidate_end = end.max(item.end)
      if item.start > end || candidate_end - start > 2147483647L {
        break
      }
      end = candidate_end
      after += 1
    }
    let decoded = self.read_range(start, (end - start).to_int())
    for i in first..<after {
      let item = planned[i]
      if item.start == start && item.end == end {
        result[item.slot] = decoded
      } else {
        result[item.slot] = decoded[(item.start - start).to_int():(item.end -
        start).to_int()].to_owned()
      }
    }
    first = after
  }
  result
}
