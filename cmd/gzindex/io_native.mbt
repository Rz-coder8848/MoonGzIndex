///|
#borrow(path)
extern "C" fn native_open(path : Bytes) -> Int32 = "gz_open"

///|
extern "C" fn source_size(fd : Int32) -> Int64 = "gz_size"

///|
extern "C" fn close_source(fd : Int32) -> Unit = "gz_close"

///|
extern "C" fn read_at(fd : Int32, position : Int64, length : Int32) -> Bytes = "gz_read"

///|
#borrow(data)
extern "C" fn write_bytes(fd : Int32, data : Bytes) -> Bool = "gz_write"

///|
#borrow(data)
extern "C" fn write_error_bytes(data : Bytes) -> Unit = "gz_error"

///|
#borrow(path)
extern "C" fn native_exists(path : Bytes) -> Bool = "gz_exists"

///|
#borrow(path)
extern "C" fn create_temp(path : Bytes) -> Int32 = "gz_create"

///|
extern "C" fn process_id() -> Int32 = "gz_pid"

///|
extern "C" fn flush_and_close(fd : Int32) -> Bool = "gz_flush_close"

///|
#borrow(path)
extern "C" fn remove_temp(path : Bytes) -> Unit = "gz_remove"

///|
#borrow(from, to)
extern "C" fn publish_temp(from : Bytes, to : Bytes, replace : Bool) -> Bool = "gz_publish"

///|
fn command_args() -> ArrayView[String] {
  @env.args()[1:]
}

///|
fn open_source(path : String) -> Int32 raise {
  let fd = native_open(@utf8.encode(path))
  guard fd >= 0 else { fail("cannot open regular file: " + path) }
  fd
}

///|
fn sidecar_exists(path : String) -> Bool {
  native_exists(@utf8.encode(path))
}

///|
fn read_sidecar(path : String) -> Bytes raise {
  let fd = open_source(path)
  defer close_source(fd)
  let size = source_size(fd)
  guard size >= 0L && size <= 67108864L else {
    fail("invalid sidecar file or size")
  }
  let data = read_at(fd, 0L, size.to_int())
  guard data.length().to_int64() == size else {
    fail("sidecar changed during read")
  }
  data
}

///|
fn save_file(path : String, replace : Bool, emit : (Int32) -> Bool) -> Bool {
  for attempt in 0..<100 {
    let temporary = @utf8.encode(
      path + ".gzindex-\{process_id()}-\{attempt}.tmp",
    )
    let fd = create_temp(temporary)
    if fd == -2 {
      continue
    }
    if fd < 0 {
      break
    }
    defer remove_temp(temporary)
    let written = emit(fd)
    let flushed = flush_and_close(fd)
    if written &&
      flushed &&
      publish_temp(temporary, @utf8.encode(path), replace) {
      return true
    }
    break
  }
  write_error("gzindex: unable to publish output at " + path)
  false
}

///|
fn save_sidecar(path : String, data : Bytes) -> Bool {
  save_file(path, true, fd => write_bytes(fd, data))
}

///|
fn save_new_file(path : String, emit : (Int32) -> Bool) -> Bool {
  save_file(path, false, emit)
}

///|
extern "C" fn configure_stdout() -> Unit = "gz_binary_stdout"
