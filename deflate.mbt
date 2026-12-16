///|
priv struct BitReader {
  source : Source
  mut byte : Int64
  mut bit : Int32
}

///|
fn BitReader::read(self : BitReader, width : Int32) -> Int32 raise {
  let mut value = 0
  let mut used = 0
  while used < width {
    let take = (width - used).min(8 - self.bit)
    let byte = self.source.at(self.byte)
    let mask = (1 << take) - 1
    value = value | (((byte >> self.bit) & mask) << used)
    self.advance(take)
    used += take
  }
  value
}

///|
fn BitReader::advance(self : BitReader, width : Int32) -> Unit {
  let end = self.bit + width
  if end >= 8 {
    self.byte += (end >> 3).to_int64()
  }
  self.bit = end & 7
}

///|
/// The gzip trailer provides bytes after the final DEFLATE symbol. Peeking
/// never advances the cursor, so block boundaries retain their exact offset.
fn BitReader::prefix(self : BitReader) -> Int32 raise {
  let low = self.source.at(self.byte)
  let high = self.source.at(self.byte + 1L)
  ((low | (high << 8)) >> self.bit) & 511
}

///|
fn BitReader::align(self : BitReader) -> Unit {
  if self.bit != 0 {
    self.byte += 1L
    self.bit = 0
  }
}

///|
priv struct Huffman {
  counts : FixedArray[Int32]
  symbols : FixedArray[Int32]
  prefix : FixedArray[Int32]
}

///|
fn huffman(lengths : Array[Int32], complete~ : Bool = true) -> Huffman raise {
  let counts = FixedArray::make(16, 0)
  for width in lengths {
    counts[width] += 1
  }
  let used = lengths.length() - counts[0]
  counts[0] = 0
  let mut free = 1
  let offsets = FixedArray::make(16, 0)
  for width in 1..<16 {
    free = free * 2 - counts[width]
    guard free >= 0 else { raise IndexError::InvalidDeflate }
    offsets[width] = offsets[width - 1] + counts[width - 1]
  }
  guard free == 0 || (!complete && (used == 0 || (used == 1 && counts[1] == 1))) else {
    raise IndexError::InvalidDeflate
  }
  let symbols = FixedArray::make(used, 0)
  for i, width in lengths {
    if width != 0 {
      symbols[offsets[width]] = i
      offsets[width] += 1
    }
  }
  // Index by the next nine wire bits. A short code occupies every suffix
  // combination; zero entries fall back to canonical decoding for long codes.
  let prefix = FixedArray::make(512, 0)
  let mut symbol_index = 0
  let mut code = 0
  for width in 1..<=9 {
    for i in 0..<counts[width] {
      let canonical = code + i
      let mut wire = 0
      for bit in 0..<width {
        wire = (wire << 1) | ((canonical >> bit) & 1)
      }
      let entry = (symbols[symbol_index] << 4) | width
      symbol_index += 1
      for suffix in 0..<(1 << (9 - width)) {
        prefix[wire | (suffix << width)] = entry
      }
    }
    code = (code + counts[width]) << 1
  }
  { counts, symbols, prefix, }
}

///|
fn Huffman::decode(self : Huffman, bits : BitReader) -> Int32 raise {
  let entry = self.prefix[bits.prefix()]
  if entry != 0 {
    bits.advance(entry & 15)
    return entry >> 4
  }
  let mut code = 0
  let mut first = 0
  let mut index = 0
  for width in 1..<16 {
    code = (code << 1) | bits.read(1)
    let count = self.counts[width]
    if code - first < count {
      return self.symbols[index + code - first]
    }
    first = (first + count) << 1
    index += count
  }
  raise IndexError::InvalidDeflate
}

///|
let fixed_literals : Huffman = try! huffman(
  Array::makei(288, i => {
    if i < 144 {
      8
    } else if i < 256 {
      9
    } else if i < 280 {
      7
    } else {
      8
    }
  }),
)

///|
let fixed_distances : Huffman = try! huffman(Array::make(32, 5))

///|
let code_order : FixedArray[Int32] = [
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
]

///|
fn dynamic_tables(bits : BitReader) -> (Huffman, Huffman) raise {
  let literals = bits.read(5) + 257
  let distances = bits.read(5) + 1
  let codes = bits.read(4) + 4
  guard literals <= 286 else { raise IndexError::InvalidDeflate }
  let widths = Array::make(19, 0)
  for i in 0..<codes {
    widths[code_order[i]] = bits.read(3)
  }
  let alphabet = huffman(widths)
  let lengths = []
  while lengths.length() < literals + distances {
    let symbol = alphabet.decode(bits)
    let (width, count) = match symbol {
      16 => {
        guard lengths.length() > 0 else { raise IndexError::InvalidDeflate }
        (lengths[lengths.length() - 1], bits.read(2) + 3)
      }
      17 => (0, bits.read(3) + 3)
      18 => (0, bits.read(7) + 11)
      _ => (symbol, 1)
    }
    guard count <= literals + distances - lengths.length() else {
      raise IndexError::InvalidDeflate
    }
    for _ in 0..<count {
      lengths.push(width)
    }
  }
  guard lengths[256] != 0 else { raise IndexError::InvalidDeflate }
  (
    huffman(Array::makei(literals, i => lengths[i]), complete=false),
    huffman(Array::makei(distances, i => lengths[literals + i]), complete=false),
  )
}

///|
priv struct Window {
  data : FixedArray[Int32]
  mut next : Int32
  mut filled : Int32
}

///|
fn Window::new(history : Bytes) -> Window {
  let window = { data: FixedArray::make(32768, 0), next: 0, filled: 0, }
  for byte in history {
    window.put(byte.to_int())
  }
  window
}

///|
fn Window::put(self : Window, byte : Int32) -> Unit {
  self.data[self.next] = byte
  self.next = (self.next + 1) & 32767
  self.filled = (self.filled + 1).min(32768)
}

///|
fn Window::snapshot(self : Window) -> Bytes {
  Bytes::makei(self.filled, i => {
    self.data[(self.next - self.filled + i) & 32767].to_byte()
  })
}

///|
let length_base : FixedArray[Int32] = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83,
  99, 115, 131, 163, 195, 227, 258,
]

///|
fn decode_block(
  bits : BitReader,
  window : Window,
  emit : (Int32) -> Bool raise,
) -> (Bool, Bool) raise {
  let final_block = bits.read(1) == 1
  let kind = bits.read(2)
  if kind == 0 {
    bits.align()
    let count = bits.read(16)
    guard (count ^ bits.read(16)) == 65535 else {
      raise IndexError::InvalidDeflate
    }
    for _ in 0..<count {
      if !emit(bits.read(8)) {
        return (final_block, false)
      }
    }
    return (final_block, true)
  }
  let (literals, distances) = match kind {
    1 => (fixed_literals, fixed_distances)
    2 => dynamic_tables(bits)
    _ => raise IndexError::InvalidDeflate
  }
  while true {
    let literal = literals.decode(bits)
    if literal < 256 {
      if !emit(literal) {
        return (final_block, false)
      }
    } else if literal == 256 {
      return (final_block, true)
    } else {
      guard literal <= 285 else { raise IndexError::InvalidDeflate }
      let code = literal - 257
      let extra = if code < 8 || code == 28 { 0 } else { code / 4 - 1 }
      let len = length_base[code] + bits.read(extra)
      let dist_code = distances.decode(bits)
      guard dist_code < 30 else { raise IndexError::InvalidDeflate }
      let distance = if dist_code < 4 {
        dist_code + 1
      } else {
        let extra = dist_code / 2 - 1
        ((2 + (dist_code & 1)) << extra) + 1 + bits.read(extra)
      }
      guard distance <= window.filled else { raise IndexError::InvalidDeflate }
      for _ in 0..<len {
        let byte = window.data[(window.next - distance) & 32767]
        if !emit(byte) {
          return (final_block, false)
        }
      }
    }
  } nobreak {
    raise IndexError::InvalidDeflate
  }
}
