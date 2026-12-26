///|
priv suberror CliError {
  Diagnostic(String)
}

///|
fn parse_decimal(text : String, limit : Int64) -> Int64 raise {
  let mut value = 0L
  guard text.length() > 0 else {
    raise Diagnostic("expected a decimal integer")
  }
  for c in text {
    let digit = (c.to_int() - '0'.to_int()).to_int64()
    guard digit >= 0L && digit <= 9L && value <= (limit - digit) / 10L else {
      raise Diagnostic("invalid or out-of-range decimal integer: " + text)
    }
    value = value * 10L + digit
  }
  value
}

///|
fn open_source(path : String) -> Int32 raise {
  let fd = open_regular(path)
  guard fd >= 0 else { raise Diagnostic("cannot open regular file: " + path) }
  fd
}

///|
fn read_sidecar(path : String) -> Bytes raise {
  let fd = open_source(path)
  defer close_source(fd)
  let size = source_size(fd)
  guard size >= 0L && size <= 67108864L else {
    raise Diagnostic("invalid sidecar file or size")
  }
  let data = read_at(fd, 0L, size.to_int())
  guard data.length().to_int64() == size else {
    raise Diagnostic("sidecar changed during read")
  }
  data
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
      raise Diagnostic("gzip file changed during read")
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
  verify_on_load : Bool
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
  let mut verify_on_load = false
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
      ["--verify-on-load", .. rest] if (operation == Read || operation == Info) &&
        !verify_on_load => {
        verify_on_load = true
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
      [option, ..] =>
        raise Diagnostic("invalid, duplicate or incomplete option: " + option)
    }
  }
  { index_path, require_index, verify_on_load, scan_limit, output, as_json, }
}

///|
fn find_sidecar(path : String, options : CommandOptions) -> String? raise {
  let sidecar = options.index_path.unwrap_or(path + ".mgzi")
  if sidecar_exists(sidecar) {
    return Some(sidecar)
  }
  guard options.index_path is None && !options.require_index else {
    raise Diagnostic(
      "required sidecar is missing: " + sidecar + ". Run build first.",
    )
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
    if options.verify_on_load && sidecar is Some(_) {
      let max_output_bytes = options.scan_limit.unwrap_or(9223372036854775807L)
      index.verify(max_output_bytes~)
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
  interval : Int64?,
  options : CommandOptions,
) -> Unit raise {
  if options.index_path is Some(destination) {
    guard !sidecar_exists(destination) else {
      raise Diagnostic(
        "index path already exists: " + destination + ". Choose a new path.",
      )
    }
  }
  let max_output_bytes = options.scan_limit.unwrap_or(9223372036854775807L)
  with_source(path, (size, fetch) => {
    let index = @indexlib.build_index_from(
      size,
      fetch,
      interval?,
      max_output_bytes~,
    )
    let encoded = index.to_sidecar()
    let destination = options.index_path.unwrap_or(path + ".mgzi")
    let saved = match options.index_path {
      None => save_sidecar(destination, encoded)
      Some(_) => save_new_file(destination, fd => write_bytes(fd, encoded))
    }
    guard saved else {
      raise Diagnostic(
        "unable to save the sidecar. Check the destination directory.",
      )
    }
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
            raise Diagnostic("unable to write the requested range")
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
        guard saved else {
          raise Diagnostic(
            "unable to save the requested range. Choose a new writable path.",
          )
        }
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
  #|Usage:
  #|  gzindex build FILE [INTERVAL] [--max-output BYTES] [--index PATH]
  #|  gzindex read FILE OFFSET LENGTH [-o OUTPUT] [--require-index] [--verify-on-load] [--max-output BYTES] [--index PATH]
  #|  gzindex info FILE [--json] [--require-index] [--verify-on-load] [--max-output BYTES] [--index PATH]
  #|  gzindex verify FILE [--max-output BYTES] [--index PATH]
  #|  --verify-on-load checks every saved checkpoint before read or info (full scan).

///|
fn command() -> Unit raise {
  match command_args() {
    ["--help"] => println(usage)
    ["build", path, interval, .. args] if !interval.has_prefix("-") =>
      build(
        path,
        Some(parse_decimal(interval, 9223372036854775807L)),
        parse_options(args, Build),
      )
    ["build", path, .. args] => build(path, None, parse_options(args, Build))
    ["read", path, offset, length, .. args] =>
      read(path, offset, length, parse_options(args, Read))
    ["info", path, .. args] => info(path, parse_options(args, Info))
    ["verify", path, .. args] => verify(path, parse_options(args, Verify))
    _ => {
      write_error(usage)
      @env.exit(2)
    }
  }
}

///|
fn main {
  configure_stdout()
  command() catch {
    error => {
      let message = match error {
        CliError::Diagnostic(message) => message
        @indexlib.IndexError::SourceMismatch =>
          "sidecar belongs to a different gzip file. Rebuild the index, using a new path with --index."
        @indexlib.IndexError::IndexTooLarge =>
          "index exceeds 64 MiB. Omit INTERVAL for adaptive spacing or retry: gzindex build FILE 4194304"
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

///|
fn write_error(message : String) -> Unit {
  write_error_bytes(@utf8.encode(message))
}
