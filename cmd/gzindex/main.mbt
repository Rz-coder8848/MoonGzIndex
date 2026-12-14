///|
extern "js" fn read_file(path : String) -> Bytes =
  #| (path) => {
  #|   try {
  #|     return process.getBuiltinModule("node:fs").readFileSync(path)
  #|   } catch (error) {
  #|     console.error(error.message)
  #|     process.exit(1)
  #|   }
  #| }

///|
extern "js" fn write_output(data : Bytes) -> Unit =
  #| (data) => { process.stdout.write(data) }

///|
extern "js" fn write_error(message : String) -> Unit =
  #| (message) => { console.error(message) }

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
fn main {
  let usage = "Usage: gzindex read FILE OFFSET LENGTH"
  match @env.args()[:] {
    [_, _, "--help"] => println(usage)
    [_, _, "read", path, offset, length] =>
      try {
        let offset = parse_decimal(offset, 9223372036854775807L)
        let length = parse_decimal(length, 2147483647L).to_int()
        let index = @indexlib.build_index(read_file(path))
        write_output(index.read_range(offset, length))
      } catch {
        error => {
          write_error("gzindex: " + error.to_string())
          @env.exit(1)
        }
      }
    _ => {
      write_error(usage)
      @env.exit(2)
    }
  }
}
