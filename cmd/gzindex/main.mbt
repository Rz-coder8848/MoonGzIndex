///|
extern "js" fn open_source(path : String) -> Int32 =
  #| (path) => {
  #|   const fs = process.getBuiltinModule("node:fs")
  #|   try {
  #|     const fd = fs.openSync(path, "r")
  #|     if (fs.fstatSync(fd).isFile()) return fd
  #|     fs.closeSync(fd)
  #|     console.error("gzindex: expected a regular file")
  #|   } catch (error) { console.error("gzindex: " + error.message) }
  #|   process.exit(1)
  #| }

///|
extern "js" fn source_size(fd : Int32) -> Int64 =
  #| fd => process.getBuiltinModule("node:fs").fstatSync(fd, { bigint: true }).size

///|
extern "js" fn close_source(fd : Int32) -> Unit =
  #| fd => process.getBuiltinModule("node:fs").closeSync(fd)

///|
extern "js" fn read_at(fd : Int32, position : Int64, length : Int32) -> Bytes =
  #| (fd, position, length) => {
  #|   const fs = process.getBuiltinModule("node:fs")
  #|   const out = Buffer.alloc(length)
  #|   let got = 0
  #|   try {
  #|     while (got < length) {
  #|       const n = fs.readSync(fd, out, got, length - got, position + BigInt(got))
  #|       if (!n) break
  #|       got += n
  #|     }
  #|     return out.subarray(0, got)
  #|   } catch (error) {
  #|     console.error("gzindex: " + error.message)
  #|     return Buffer.alloc(0)
  #|   }
  #| }

///|
extern "js" fn sidecar_exists(path : String) -> Bool =
  #| path => process.getBuiltinModule("node:fs").existsSync(path)

///|
extern "js" fn read_sidecar(path : String) -> Bytes =
  #| (path) => {
  #|   const fs = process.getBuiltinModule("node:fs")
  #|   let fd
  #|   try {
  #|     fd = fs.openSync(path, "r")
  #|     const stat = fs.fstatSync(fd)
  #|     if (!stat.isFile() || stat.size > 64 * 1024 * 1024) {
  #|       throw new Error("invalid sidecar file or size")
  #|     }
  #|     const out = Buffer.alloc(stat.size)
  #|     let got = 0
  #|     while (got < out.length) {
  #|       const n = fs.readSync(fd, out, got, out.length - got, got)
  #|       if (!n) throw new Error("sidecar changed during read")
  #|       got += n
  #|     }
  #|     return out
  #|   } catch (error) {
  #|     console.error("gzindex: " + error.message)
  #|     process.exitCode = 1
  #|     return Buffer.alloc(0)
  #|   } finally {
  #|     if (fd !== undefined) fs.closeSync(fd)
  #|   }
  #| }

///|
extern "js" fn save_sidecar(path : String, data : Bytes) -> Bool =
  #| (path, data) => {
  #|   const fs = process.getBuiltinModule("node:fs")
  #|   const p = process.getBuiltinModule("node:path")
  #|   let directory
  #|   try {
  #|     directory = fs.mkdtempSync(p.join(p.dirname(path), ".gzindex-"))
  #|     const temporary = p.join(directory, "index")
  #|     fs.writeFileSync(temporary, data, { flag: "wx", flush: true })
  #|     fs.renameSync(temporary, path)
  #|     return true
  #|   } catch (error) {
  #|     console.error("gzindex: " + error.message)
  #|     return false
  #|   } finally {
  #|     if (directory !== undefined) fs.rmSync(directory, { recursive: true, force: true })
  #|   }
  #| }

///|
extern "js" fn write_bytes(fd : Int32, data : Bytes) -> Bool =
  #| (fd, data) => {
  #|   try {
  #|     const fs = process.getBuiltinModule("node:fs")
  #|     let written = 0
  #|     while (written < data.length) {
  #|       const count = fs.writeSync(fd, data, written, data.length - written)
  #|       if (count === 0) return false
  #|       written += count
  #|     }
  #|     return true
  #|   } catch (error) {
  #|     console.error("gzindex: " + error.message)
  #|     return false
  #|   }
  #| }

///|
/// Keep the destination absent until decoding and all output writes succeed.
extern "js" fn save_new_file(path : String, emit : (Int32) -> Bool) -> Bool =
  #| (path, emit) => {
  #|   const fs = process.getBuiltinModule("node:fs")
  #|   const paths = process.getBuiltinModule("node:path")
  #|   let directory
  #|   let temporary
  #|   let fd
  #|   try {
  #|     if (fs.lstatSync(path, { throwIfNoEntry: false }) !== undefined) {
  #|       throw new Error("output already exists: " + path)
  #|     }
  #|     directory = fs.mkdtempSync(paths.join(paths.dirname(path), ".gzindex-range-"))
  #|     temporary = paths.join(directory, "output")
  #|     fd = fs.openSync(temporary, "wx")
  #|     if (!emit(fd)) return false
  #|     fs.fsyncSync(fd)
  #|     const toClose = fd
  #|     fd = undefined
  #|     fs.closeSync(toClose)
  #|     // linkSync creates the destination only if the name is still unused.
  #|     fs.linkSync(temporary, path)
  #|     return true
  #|   } catch (error) {
  #|     console.error("gzindex: " + error.message)
  #|     return false
  #|   } finally {
  #|     try {
  #|       if (fd !== undefined) fs.closeSync(fd)
  #|       if (temporary !== undefined && fs.existsSync(temporary)) fs.unlinkSync(temporary)
  #|       if (directory !== undefined) fs.rmdirSync(directory)
  #|     } catch (error) {
  #|       console.error("gzindex: unable to remove temporary output: " + error.message)
  #|     }
  #|   }
  #| }

///|
extern "js" fn write_error(message : String) -> Unit =
  #| message => { console.error(message) }

///|
fn parse_decimal(text : String, limit : Int64) -> Int64 raise {
  let mut value = 0L
  guard text.length() > 0 else { fail("expected a decimal integer") }
  for c in text {
    let digit = (c.to_int() - '0'.to_int()).to_int64()
    guard digit >= 0L && digit <= 9L && value <= (limit - digit) / 10L else {
      fail("invalid or out-of-range decimal integer: " + text)
    }
    value = value * 10L + digit
  }
  value
}

///|
fn with_source(
  path : String,
  run : (Int64, (Int64, Int32) -> Bytes raise) -> Unit raise,
) -> Unit raise {
  let fd = open_source(path)
  defer close_source(fd)
  let fetch = fn(offset, length) raise {
    let bytes = read_at(fd, offset, length)
    guard bytes.length() == length else {
      fail("gzip file changed during read")
    }
    bytes
  }
  run(source_size(fd), fetch)
}

///|
#derive(Eq)
priv enum Operation {
  Build
  Read
  Info
  Verify
}

///|
priv struct CommandOptions {
  index_path : String?
  require_index : Bool
  scan_limit : Int64?
  output : String?
  as_json : Bool
}

///|
fn parse_options(
  args : ArrayView[String],
  operation : Operation,
) -> CommandOptions raise {
  let mut pending = args
  let mut index_path = None
  let mut require_index = false
  let mut scan_limit = None
  let mut output = None
  let mut as_json = false
  while true {
    match pending {
      [] => break
      ["--require-index", .. rest] if (operation == Read || operation == Info) &&
        !require_index => {
        require_index = true
        pending = rest
      }
      ["--index", destination, .. rest] if index_path is None => {
        index_path = Some(destination)
        pending = rest
      }
      ["--max-output", limit, .. rest] if scan_limit is None => {
        scan_limit = Some(parse_decimal(limit, 9223372036854775807L))
        pending = rest
      }
      ["-o" | "--output", destination, .. rest] if operation == Read &&
        output is None => {
        output = Some(destination)
        pending = rest
      }
      ["--json", .. rest] if operation == Info && !as_json => {
        as_json = true
        pending = rest
      }
      [option, ..] => fail("invalid, duplicate or incomplete option: " + option)
    }
  }
  { index_path, require_index, scan_limit, output, as_json, }
}

///|
fn find_sidecar(path : String, options : CommandOptions) -> String? raise {
  let sidecar = options.index_path.unwrap_or(path + ".mgzi")
  if sidecar_exists(sidecar) {
    return Some(sidecar)
  }
  guard options.index_path is None && !options.require_index else {
    fail("required sidecar is missing: " + sidecar + ". Run build first.")
  }
  None
}

///|
fn with_index(
  path : String,
  options : CommandOptions,
  run : (@indexlib.Index) -> Unit raise,
) -> Unit raise {
  let sidecar = find_sidecar(path, options)
  with_source(path, (size, fetch) => {
    let index = match sidecar {
      Some(location) =>
        @indexlib.load_index_from(read_sidecar(location), size, fetch)
      None => {
        let max_output_bytes = options.scan_limit.unwrap_or(
          9223372036854775807L,
        )
        @indexlib.build_index_from(size, fetch, max_output_bytes~)
      }
    }
    run(index)
  })
}

///|
fn verify(path : String, options : CommandOptions) -> Unit raise {
  let sidecar = find_sidecar(path, options)
  let max_output_bytes = options.scan_limit.unwrap_or(9223372036854775807L)
  with_source(path, (size, fetch) => {
    let verified = match sidecar {
      Some(location) => {
        let index = @indexlib.load_index_from(
          read_sidecar(location),
          size,
          fetch,
        )
        index.verify(max_output_bytes~)
        index.uncompressed_size()
      }
      None => @indexlib.verify_source(size, fetch, max_output_bytes~)
    }
    println("verified_bytes=\{verified}")
  })
}

///|
fn build(
  path : String,
  interval : Int64,
  options : CommandOptions,
) -> Unit raise {
  if options.index_path is Some(destination) {
    guard !sidecar_exists(destination) else {
      fail("index path already exists: " + destination + ". Choose a new path.")
    }
  }
  let max_output_bytes = options.scan_limit.unwrap_or(9223372036854775807L)
  with_source(path, (size, fetch) => {
    let index = @indexlib.build_index_from(
      size,
      fetch,
      interval~,
      max_output_bytes~,
    )
    let encoded = index.to_sidecar()
    let destination = options.index_path.unwrap_or(path + ".mgzi")
    let saved = match options.index_path {
      None => save_sidecar(destination, encoded)
      Some(_) => save_new_file(destination, fd => write_bytes(fd, encoded))
    }
    guard saved else { fail("unable to save the sidecar") }
    println(destination)
  })
}

///|
fn read(
  path : String,
  start : String,
  size : String,
  options : CommandOptions,
) -> Unit raise {
  let offset = parse_decimal(start, 9223372036854775807L)
  let length = parse_decimal(size, 9223372036854775807L)
  with_index(path, options, index => {
    let emit = fn(fd) raise {
      ignore(
        index.read_range_to(offset, length, chunk => {
          guard write_bytes(fd, chunk) else {
            fail("unable to write the requested range")
          }
        }),
      )
    }
    match options.output {
      None => emit(1)
      Some(destination) => {
        let mut failure : Error? = None
        let saved = save_new_file(destination, fd => {
          try emit(fd) catch {
            error => {
              failure = Some(error)
              false
            }
          } noraise {
            _ => true
          }
        })
        if failure is Some(error) {
          raise error
        }
        guard saved else { fail("unable to save the requested range") }
      }
    }
  })
}

///|
fn info(path : String, options : CommandOptions) -> Unit raise {
  with_index(path, options, index => {
    if options.as_json {
      let stats = index.stats()
      let payload = @json.Json::object({
        "compressed_bytes": @json.Json::string(
          stats.compressed_bytes.to_string(),
        ),
        "uncompressed_bytes": @json.Json::string(
          stats.uncompressed_bytes.to_string(),
        ),
        "checkpoints": @json.Json::number(stats.checkpoints.to_double()),
        "history_bytes": @json.Json::number(stats.history_bytes.to_double()),
        "sidecar_bytes": @json.Json::number(stats.sidecar_bytes.to_double()),
        "max_checkpoint_span_bytes": @json.Json::string(
          stats.max_checkpoint_span_bytes.to_string(),
        ),
      })
      println(payload.stringify())
    } else {
      println("uncompressed_bytes=\{index.uncompressed_size()}")
      println("checkpoints=\{index.checkpoint_count()}")
    }
  })
}

///|
let usage : String =
  #| Usage:
  #|   gzindex build FILE [INTERVAL] [--max-output BYTES] [--index PATH]
  #|   gzindex read FILE OFFSET LENGTH [-o OUTPUT] [--require-index] [--max-output BYTES] [--index PATH]
  #|   gzindex info FILE [--json] [--require-index] [--max-output BYTES] [--index PATH]
  #|   gzindex verify FILE [--max-output BYTES] [--index PATH]

///|
fn command() -> Unit raise {
  match @env.args()[:] {
    [_, _, "--help"] => println(usage)
    [_, _, "build", path, interval, .. args] if !interval.has_prefix("-") =>
      build(
        path,
        parse_decimal(interval, 9223372036854775807L),
        parse_options(args, Build),
      )
    [_, _, "build", path, .. args] =>
      build(path, 1048576L, parse_options(args, Build))
    [_, _, "read", path, offset, length, .. args] =>
      read(path, offset, length, parse_options(args, Read))
    [_, _, "info", path, .. args] => info(path, parse_options(args, Info))
    [_, _, "verify", path, .. args] => verify(path, parse_options(args, Verify))
    _ => {
      write_error(usage)
      @env.exit(2)
    }
  }
}

///|
fn main {
  command() catch {
    error => {
      let message = match error {
        @indexlib.IndexError::SourceMismatch =>
          "sidecar belongs to a different gzip file. Rebuild the index, using a new path with --index."
        @indexlib.IndexError::InvalidIndex =>
          "sidecar is invalid or disagrees with the gzip stream. Rebuild the index, using a new path with --index."
        @indexlib.IndexError::OutputLimitExceeded(limit) =>
          "uncompressed data exceeds the \{limit}-byte scan limit"
        _ => error.to_string()
      }
      write_error("gzindex: " + message)
      @env.exit(1)
    }
  }
}
