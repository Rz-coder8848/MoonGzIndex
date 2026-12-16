///|
test "arbitrary ranges match across concatenated gzip members" {
  let left = Bytes::makei(70001, i => (i % 251).to_byte())
  let right = b"\x00\xfflate member"
  let empty = @gzip.compress(b""[:])
  let source = @gzip.compress(left[:]) + empty + @gzip.compress(right[:])
  let index = @moon_gzindex.build_index(source)
  let plain = left + right
  assert_eq(index.uncompressed_size(), plain.length().to_int64())
  for i in 0..<256 {
    let offset = i * 4079 % plain.length()
    let length = i * 83 % 512
    let end = (offset + length).min(plain.length())
    assert_true(
      plain[offset:end].equal_to_bytes(
        index.read_range(offset.to_int64(), length),
      ),
    )
  }
  assert_eq(index.read_range(69999L, 5), b"\xdd\xde\x00\xffl")
  assert_eq(index.read_range(70001L, 100), right)
}

///|
test "empty member and EOF ranges" {
  let index = @moon_gzindex.build_index(@gzip.compress(b""[:]))
  assert_eq(index.uncompressed_size(), 0L)
  assert_eq(index.read_range(0L, 4), b"")
  let one = @moon_gzindex.build_index(@gzip.compress(b"A"[:]))
  assert_eq(one.read_range(1L, 2147483647), b"")
  assert_eq(one.read_range(0L, 0), b"")
  assert_true((Ok(one.read_range(2L, 1)) catch { e => Err(e) }) is Err(_))
  assert_true((Ok(one.read_range(0L, -1)) catch { e => Err(e) }) is Err(_))
}

///|
test "corrupt trailer and truncated member are rejected during indexing" {
  let valid = @gzip.compress(b"payload"[:])
  let bad = Bytes::makei(valid.length(), i => {
    if i == valid.length() - 8 {
      (valid[i].to_int() ^ 1).to_byte()
    } else {
      valid[i]
    }
  })
  let truncated = Bytes::makei(valid.length() - 1, i => valid[i])
  for data in [bad, truncated, b"", valid + b"x"] {
    assert_true(
      (Ok(@moon_gzindex.build_index(data)) catch { e => Err(e) }) is Err(_),
    )
  }
}

///|
test "persistent late checkpoint avoids reading the source prefix" {
  let mut seed = 71231U
  let plain = Bytes::makei(900000, _ => {
    seed = seed ^ (seed << 13)
    seed = seed ^ (seed >> 17)
    seed = seed ^ (seed << 5)
    seed.to_byte()
  })
  let source = @gzip.compress(plain[:], fast_store=true)
  let index = @moon_gzindex.build_index(source, interval=65536L)
  assert_true(index.checkpoint_count() > 4)
  let sidecar = index.to_sidecar()
  let requests : Array[(Int64, Int32)] = []
  let reopened = @moon_gzindex.load_index_from(
    sidecar,
    source.length().to_int64(),
    fn(offset, length) {
      requests.push((offset, length))
      Bytes::makei(length, i => source[offset.to_int() + i])
    },
  )
  requests.clear()
  assert_true(
    plain[820000:820500].equal_to_bytes(reopened.read_range(820000L, 500)),
  )
  assert_true(requests.length() > 0)
  for request in requests {
    assert_true(request.0 > 700000L)
  }
}

///|
test "sidecar rejects damage and changed source" {
  let source = @gzip.compress(b"first member"[:])
  let sidecar = @moon_gzindex.build_index(source).to_sidecar()
  assert_eq(
    @moon_gzindex.load_index(sidecar, source).read_range(6L, 6),
    b"member",
  )
  let damaged = Bytes::makei(sidecar.length(), i => {
    if i == 8 {
      (sidecar[i].to_int() ^ 1).to_byte()
    } else {
      sidecar[i]
    }
  })
  let changed = Bytes::makei(source.length(), i => {
    if i == 4 {
      (source[i].to_int() ^ 1).to_byte()
    } else {
      source[i]
    }
  })
  assert_true(
    (Ok(@moon_gzindex.load_index(damaged, source)) catch { e => Err(e) })
    is Err(_),
  )
  assert_true(
    (Ok(@moon_gzindex.load_index(sidecar, changed)) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "native acceptance beyond 4 GiB" {
  guard @env.get_env_var("MOONGZINDEX_LARGE_TEST") == Some("1") else { return }
  let sample = Bytes::makei(1048576, _ => b'Z')
  let compressed_member = @gzip.compress(sample[:])
  let tail = @gzip.compress(b"end\x00"[:])
  let packed = @buffer.Buffer()
  for _ in 0..<4096 {
    packed.write_bytesview(compressed_member[:])
  }
  packed.write_bytesview(tail[:])
  let bytes = packed.to_bytes()
  let index = @moon_gzindex.build_index(bytes)
  assert_eq(index.uncompressed_size(), 4294967300L)
  let index = @moon_gzindex.load_index(index.to_sidecar(), bytes)
  assert_eq(index.read_range(4294967294L, 6), b"ZZend\x00")
  assert_eq(index.read_range(4294967297L, 3), b"nd\x00")
}

///|
test "stream a clamped range through multiple bounded chunks and members" {
  let left = Bytes::makei(90003, i => (i % 251).to_byte())
  let right = Bytes::makei(61000, i => (i % 241).to_byte())
  let plain = left + right
  let index = @moon_gzindex.build_index(
    @gzip.compress(left[:]) + @gzip.compress(right[:]),
  )
  let chunks : Array[Bytes] = []
  let total = index.read_range_to(17L, 9223372036854775807L, bytes => {
    chunks.push(bytes)
  })
  assert_eq(total, plain.length().to_int64() - 17L)
  assert_eq(chunks.map(bytes => bytes.length()), [65536, 65536, 19914])
  let mut pos = 17
  for chunk in chunks {
    assert_true(plain[pos:pos + chunk.length()].equal_to_bytes(chunk))
    pos += chunk.length()
  }
  assert_eq(pos, plain.length())
  assert_eq(
    index.read_range_to(pos.to_int64(), 3L, _ => fail("unexpected chunk")),
    0L,
  )
}

///|
test "streaming propagates sink errors and leaves subsequent reads usable" {
  let data = @gzip.compress(Bytes::make(140000, b'Q')[:])
  let index = @moon_gzindex.build_index(data)
  let mut callbacks = 0
  let result = Ok(
    index.read_range_to(0L, 140000L, _ => {
      callbacks += 1
      fail("stop output")
    }),
  ) catch {
    err => Err(err)
  }
  assert_true(result is Err(_))
  assert_eq(callbacks, 1)
  assert_eq(index.read_range(99999L, 2), b"QQ")
}

///|
test "verify accepts empty members around nonempty checkpoints" {
  let empty = @gzip.compress(b""[:])
  let data = empty + @gzip.compress(b"abc"[:]) + empty
  let index = @moon_gzindex.load_index(
    @moon_gzindex.build_index(data).to_sidecar(),
    data,
  )
  assert_eq(index.checkpoint_count(), 1)
  index.verify()
  assert_eq(
    @moon_gzindex.verify_source(data.length().to_int64(), (offset, length) => {
      Bytes::makei(length, i => data[offset.to_int() + i])
    }),
    3L,
  )

  let empty_index = @moon_gzindex.load_index(
    @moon_gzindex.build_index(empty + empty).to_sidecar(),
    empty + empty,
  )
  assert_eq(empty_index.checkpoint_count(), 0)
  empty_index.verify()
}

///|
test "batch preserves order, duplicates and clamped ranges across members" {
  let left = @gzip.compress(b"0123456789"[:])
  let right = @gzip.compress(b"abcdefghij"[:])
  let index = @moon_gzindex.build_index(left + right)
  let requests : Array[@moon_gzindex.ByteRange] = [
    { offset: 18L, length: 100, },
    { offset: 8L, length: 5, },
    { offset: 2L, length: 6, },
    { offset: 20L, length: 1, },
    { offset: 11L, length: 4, },
    { offset: 8L, length: 5, },
    { offset: 6L, length: 0, },
  ]
  assert_eq(index.read_ranges(requests[:]), [
    b"ij", b"89abc", b"234567", b"", b"bcde", b"89abc", b"",
  ])
  assert_eq(index.read_ranges(requests[0:0]), [])
}

///|
test "batch validates before accessing the source and coalesces repeat reads" {
  let mut seed = 71231U
  let plain = Bytes::makei(510000, _ => {
    seed = seed ^ (seed << 13)
    seed = seed ^ (seed >> 17)
    seed = seed ^ (seed << 5)
    seed.to_byte()
  })
  let source = @gzip.compress(plain[:], fast_store=true)
  let saved = @moon_gzindex.build_index(source).to_sidecar()
  let mut requested_bytes = 0
  let reopen = fn() raise {
    let index = @moon_gzindex.load_index_from(
      saved,
      source.length().to_int64(),
      (offset, count) => {
        requested_bytes += count
        Bytes::makei(count, i => source[offset.to_int() + i])
      },
    )
    requested_bytes = 0
    index
  }
  let merged = reopen()
  let invalid : Array[@moon_gzindex.ByteRange] = [
    { offset: 320000L, length: 4096, },
    { offset: 510001L, length: 1, },
  ]
  assert_true(
    (Ok(merged.read_ranges(invalid[:])) catch { e => Err(e) }) is Err(_),
  )
  assert_eq(requested_bytes, 0)
  let negative : Array[@moon_gzindex.ByteRange] = [{ offset: 0L, length: -1, }]
  assert_true(
    (Ok(merged.read_ranges(negative[:])) catch { e => Err(e) }) is Err(_),
  )
  assert_eq(requested_bytes, 0)

  let requests : Array[@moon_gzindex.ByteRange] = [
    { offset: 322000L, length: 4096, },
    { offset: 320000L, length: 4096, },
    { offset: 324000L, length: 4096, },
  ]
  let actual = merged.read_ranges(requests[:])
  let batch_bytes = requested_bytes
  let one_at_a_time = reopen()
  let expected = []
  for request in requests {
    expected.push(one_at_a_time.read_range(request.offset, request.length))
  }
  assert_eq(actual, expected)
  assert_true(batch_bytes > 0 && batch_bytes * 2 < requested_bytes)
}

///|
test "index statistics use metadata only and include the tail to EOF" {
  let source = @gzip.compress(b"AA"[:]) +
    @gzip.compress(b""[:]) +
    @gzip.compress(b"BBBBB"[:])
  let saved = @moon_gzindex.build_index(source).to_sidecar()
  let mut accepts_reads = true
  let index = @moon_gzindex.load_index_from(saved, source.length().to_int64(), (
    offset,
    count,
  ) => {
    assert_true(accepts_reads)
    Bytes::makei(count, i => source[offset.to_int() + i])
  })
  accepts_reads = false
  let stats = index.stats()
  assert_eq(stats.compressed_bytes, source.length().to_int64())
  assert_eq(stats.uncompressed_bytes, 7L)
  assert_eq(stats.checkpoints, 2)
  assert_eq(stats.history_bytes, 0)
  assert_eq(stats.sidecar_bytes, saved.length())
  assert_eq(stats.max_checkpoint_span_bytes, 5L)

  let empty = @moon_gzindex.build_index(@gzip.compress(b""[:]))
  let empty_stats = empty.stats()
  assert_eq(empty_stats.checkpoints, 0)
  assert_eq(empty_stats.uncompressed_bytes, 0L)
  assert_eq(empty_stats.max_checkpoint_span_bytes, 0L)
  assert_eq(empty_stats.sidecar_bytes, empty.to_sidecar().length())
}

///|
test "output limits cover concatenated members and allow the exact boundary" {
  let source = @gzip.compress(b"abc"[:]) +
    @gzip.compress(b""[:]) +
    @gzip.compress(b"defg"[:])
  let index = @moon_gzindex.build_index(source, max_output_bytes=7L)
  assert_eq(index.uncompressed_size(), 7L)
  index.verify(max_output_bytes=7L)
  let limited = Ok(index.verify(max_output_bytes=6L)) catch {
    error => Err(error)
  }
  assert_true(limited is Err(@moon_gzindex.IndexError::OutputLimitExceeded(6L)))
  let negative = Ok(@moon_gzindex.build_index(source, max_output_bytes=-1L)) catch {
    error => Err(error)
  }
  assert_true(negative is Err(@moon_gzindex.IndexError::InvalidOutputLimit))
  let empty = @moon_gzindex.build_index(
    @gzip.compress(b""[:]),
    max_output_bytes=0L,
  )
  assert_eq(empty.uncompressed_size(), 0L)
  empty.verify(max_output_bytes=0L)
}

///|
test "a small scan limit stops the positioned source before reading the full file" {
  let mut seed = 41981U
  let plain = Bytes::makei(800000, _ => {
    seed = seed ^ (seed << 13)
    seed = seed ^ (seed >> 17)
    seed = seed ^ (seed << 5)
    seed.to_byte()
  })
  let source = @gzip.compress(plain[:], fast_store=true)
  assert_true(source.length() > 655360)
  let mut fetched = 0
  let fetch : (Int64, Int32) -> Bytes raise = (offset, count) => {
    fetched += count
    Bytes::makei(count, i => source[offset.to_int() + i])
  }
  let limited = Ok(
    @moon_gzindex.verify_source(
      source.length().to_int64(),
      fetch,
      max_output_bytes=16L,
    ),
  ) catch {
    error => Err(error)
  }
  assert_true(
    limited is Err(@moon_gzindex.IndexError::OutputLimitExceeded(16L)),
  )
  assert_true(fetched > 0 && fetched <= 65536)
}
