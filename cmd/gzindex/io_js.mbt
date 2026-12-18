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
extern "js" fn write_error_bytes(message : Bytes) -> Unit =
  #| message => { console.error(Buffer.from(message).toString("utf8")) }

///|
fn command_args() -> ArrayView[String] {
  @env.args()[2:]
}

///|
fn configure_stdout() -> Unit {

}
