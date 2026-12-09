//! 绑定随仓静态编译的标准 C `zlib 1.4`（`-DZ_PREFIX`），全部符号带 `z_` 前缀：
//! - 100% 与标准 C `libz` 字节级一致（不受宿主机 `zlib-ng` 影响，无需系统 `zlib1g-dev`）；
//! - gzip 模式通过 `z_deflateSetHeader` 显式写入 Android/Linux `OS_CODE = 3`，保证 macOS/Windows/Linux 全平台逐字节一致；
//! - 彻底隔离 `unicorn-engine-sys`（QEMU `crc32c.c.o`）导出的同名 `crc32` 符号（消除 Windows MSVC / 静态链接冲突）；
//! - 内部 `flate2` 保持纯 Rust `rust_backend`，不给 `runidbg-zygisk` 引入任何额外 `DT_NEEDED`。

use std::ffi::{c_char, c_int, c_uint, c_ulong, c_void};

pub(crate) const Z_OK: c_int = 0;
pub(crate) const Z_STREAM_ERROR: c_int = -2;
pub(crate) const Z_BUF_ERROR: c_int = -5;
pub(crate) const Z_NO_FLUSH: c_int = 0;
pub(crate) const Z_FINISH: c_int = 4;
pub(crate) const Z_BLOCK: c_int = 5;
pub(crate) const Z_TREES: c_int = 6;
pub(crate) const Z_DEFLATED: c_int = 8;
pub(crate) const Z_DEFAULT_COMPRESSION: c_int = -1;
pub(crate) const Z_DEFAULT_STRATEGY: c_int = 0;
/// RFC 1952 Unix / Linux / Android gzip OS header byte (matches Android `libz.so`).
pub(crate) const GZIP_OS_UNIX: c_int = 3;

pub(crate) type AllocFunc = unsafe extern "C" fn(*mut c_void, c_uint, c_uint) -> *mut c_void;
pub(crate) type FreeFunc = unsafe extern "C" fn(*mut c_void, *mut c_void);

#[repr(C)]
pub(crate) struct z_stream {
    pub next_in: *mut u8,
    pub avail_in: c_uint,
    pub total_in: c_ulong,
    pub next_out: *mut u8,
    pub avail_out: c_uint,
    pub total_out: c_ulong,
    pub msg: *mut c_char,
    pub state: *mut c_void,
    pub zalloc: Option<AllocFunc>,
    pub zfree: Option<FreeFunc>,
    pub opaque: *mut c_void,
    pub data_type: c_int,
    pub adler: c_ulong,
    pub reserved: c_ulong,
}

#[repr(C)]
pub(crate) struct gz_header {
    pub text: c_int,
    pub time: c_ulong,
    pub xflags: c_int,
    pub os: c_int,
    pub extra: *mut u8,
    pub extra_len: c_uint,
    pub extra_max: c_uint,
    pub name: *mut u8,
    pub name_max: c_uint,
    pub comment: *mut u8,
    pub comm_max: c_uint,
    pub hcrc: c_int,
    pub done: c_int,
}

#[inline]
#[allow(clippy::unnecessary_cast)]
pub(crate) fn ulong_to_u64(v: c_ulong) -> u64 {
    v as u64
}

extern "C" {
    pub(crate) fn z_zlibVersion() -> *const c_char;
    pub(crate) fn z_compressBound_z(source_len: usize) -> usize;
    pub(crate) fn z_compress2(
        dest: *mut u8,
        dest_len: *mut c_ulong,
        source: *const u8,
        source_len: c_ulong,
        level: c_int,
    ) -> c_int;
    pub(crate) fn z_uncompress2(
        dest: *mut u8,
        dest_len: *mut c_ulong,
        source: *const u8,
        source_len: *mut c_ulong,
    ) -> c_int;
    pub(crate) fn z_deflateInit2_(
        strm: *mut z_stream,
        level: c_int,
        method: c_int,
        window_bits: c_int,
        mem_level: c_int,
        strategy: c_int,
        version: *const c_char,
        stream_size: c_int,
    ) -> c_int;
    pub(crate) fn z_deflateSetHeader(strm: *mut z_stream, head: *mut gz_header) -> c_int;
    pub(crate) fn z_deflate(strm: *mut z_stream, flush: c_int) -> c_int;
    pub(crate) fn z_deflateEnd(strm: *mut z_stream) -> c_int;
    pub(crate) fn z_deflateReset(strm: *mut z_stream) -> c_int;
    pub(crate) fn z_deflateBound_z(strm: *mut z_stream, source_len: usize) -> usize;
    pub(crate) fn z_inflateInit2_(
        strm: *mut z_stream,
        window_bits: c_int,
        version: *const c_char,
        stream_size: c_int,
    ) -> c_int;
    pub(crate) fn z_inflate(strm: *mut z_stream, flush: c_int) -> c_int;
    pub(crate) fn z_inflateEnd(strm: *mut z_stream) -> c_int;
    pub(crate) fn z_inflateReset(strm: *mut z_stream) -> c_int;
    pub(crate) fn z_inflateReset2(strm: *mut z_stream, window_bits: c_int) -> c_int;
}
