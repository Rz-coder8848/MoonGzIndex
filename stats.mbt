///|
/// Measurements of an existing index. Byte counts are exact.
#derive(Eq)
pub struct IndexStats {
  compressed_bytes : Int64
  uncompressed_bytes : Int64
  checkpoints : Int32
  history_bytes : Int32
  sidecar_bytes : Int32
  max_checkpoint_span_bytes : Int64
}

///|
/// Inspect the index without reading the gzip source or serializing a sidecar.
/// The longest span includes the last checkpoint to EOF.
pub fn Index::stats(self : Index) -> IndexStats {
  let mut history_bytes = 0
  let mut max_span = 0L
  let mut last = 0L
  for point in self.points {
    max_span = max_span.max(point.original - last)
    last = point.original
    history_bytes += point.history.length()
  }
  {
    compressed_bytes: self.source.size,
    uncompressed_bytes: self.size,
    checkpoints: self.points.length(),
    history_bytes,
    sidecar_bytes: sidecar_header_bytes +
    sidecar_trailer_bytes +
    self.points.length() * sidecar_record_bytes +
    history_bytes,
    max_checkpoint_span_bytes: max_span.max(self.size - last),
  }
}
