#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64
#endif
#include "moonbit.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#ifdef _WIN32
#include <io.h>
#include <process.h>
#include <windows.h>
typedef wchar_t path_char;
#define open_file _wopen
#define close_file _close
#define file_read _read
#define file_write _write
#define file_seek _lseeki64
#define file_unlink _wunlink
#define file_sync _commit
#define getpid _getpid
#define file_stat struct _stat64
#define stat_fd _fstat64
#define binary _O_BINARY
#define nonblock 0
#define regular(mode) (((mode) & _S_IFMT) == _S_IFREG)
#else
#include <unistd.h>
typedef char path_char;
#define open_file open
#define close_file close
#define file_read read
#define file_write write
#define file_seek lseek
#define file_unlink unlink
#define file_sync fsync
#define file_stat struct stat
#define stat_fd fstat
#define binary 0
#define nonblock O_NONBLOCK
#define regular(mode) S_ISREG(mode)
#endif

static path_char *path_from_bytes(moonbit_bytes_t bytes) {
  int len = Moonbit_array_length(bytes);
  if (!len || memchr(bytes, 0, len)) return NULL;
#ifdef _WIN32
  int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (char *)bytes, len, NULL, 0);
  if (!count) return NULL;
  path_char *path = calloc((size_t)count + 1, sizeof(*path));
  if (path && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (char *)bytes, len, path, count)) {
    free(path);
    return NULL;
  }
#else
  path_char *path = malloc((size_t)len + 1);
  if (path) {
    memcpy(path, bytes, len);
    path[len] = 0;
  }
#endif
  return path;
}

static int64_t regular_size(int fd) {
  file_stat status;
  if (stat_fd(fd, &status) != 0 || !regular(status.st_mode)) return -1;
  return status.st_size;
}

int32_t gz_open(moonbit_bytes_t bytes) {
  path_char *path = path_from_bytes(bytes);
  if (!path) return -1;
  int fd = open_file(path, O_RDONLY | binary | nonblock);
  free(path);
  if (fd >= 0 && regular_size(fd) < 0) {
    close_file(fd);
    return -1;
  }
  return fd;
}

int64_t gz_size(int32_t fd) { return regular_size(fd); }
void gz_close(int32_t fd) { close_file(fd); }

moonbit_bytes_t gz_read(int32_t fd, int64_t position, int32_t length) {
  if (file_seek(fd, position, SEEK_SET) < 0) return moonbit_make_bytes_raw(0);
  moonbit_bytes_t out = moonbit_make_bytes_raw(length);
  int got = 0;
  while (got < length) {
    int n = file_read(fd, out + got, length - got);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) {
      moonbit_decref(out);
      return moonbit_make_bytes_raw(0);
    }
    got += n;
  }
  return out;
}

void gz_binary_stdout(void) {
#ifdef _WIN32
  if (_fileno(stdout) >= 0) _setmode(_fileno(stdout), _O_BINARY);
#endif
}

int32_t gz_write(int32_t fd, moonbit_bytes_t data) {
  int length = Moonbit_array_length(data);
  int done = 0;
  while (done < length) {
    int n = file_write(fd, data + done, length - done);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) return 0;
    done += n;
  }
  return 1;
}

void gz_error(moonbit_bytes_t data) {
  fwrite(data, 1, Moonbit_array_length(data), stderr);
  fputc('\n', stderr);
}

int32_t gz_exists(moonbit_bytes_t bytes) {
  path_char *path = path_from_bytes(bytes);
  if (!path) return 0;
#ifdef _WIN32
  int found = GetFileAttributesW(path) != INVALID_FILE_ATTRIBUTES;
#else
  struct stat status;
  int found = lstat(path, &status) == 0;
#endif
  free(path);
  return found;
}

int32_t gz_create(moonbit_bytes_t bytes) {
  path_char *path = path_from_bytes(bytes);
  if (!path) return -1;
  int fd = open_file(path, O_WRONLY | O_CREAT | O_EXCL | binary, 0600);
  int retry = errno == EEXIST;
  free(path);
  return fd < 0 && retry ? -2 : fd;
}

int32_t gz_pid(void) { return getpid(); }

int32_t gz_flush_close(int32_t fd) {
  int ok = file_sync(fd) == 0;
  return close_file(fd) == 0 && ok;
}

void gz_remove(moonbit_bytes_t bytes) {
  path_char *path = path_from_bytes(bytes);
  if (path) file_unlink(path);
  free(path);
}

int32_t gz_publish(moonbit_bytes_t src, moonbit_bytes_t dst, int32_t replace) {
  path_char *from = path_from_bytes(src);
  path_char *to = path_from_bytes(dst);
  int ok = 0;
  if (from && to) {
#ifdef _WIN32
    ok = MoveFileExW(from, to, replace ? MOVEFILE_REPLACE_EXISTING : 0) != 0;
#else
    ok = replace ? rename(from, to) == 0 : link(from, to) == 0;
#endif
  }
  free(from);
  free(to);
  return ok;
}
