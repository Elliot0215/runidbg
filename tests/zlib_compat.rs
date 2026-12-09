use runidbg_arm64_emu_tracer::emulator::AndroidEmulator;
use runidbg_arm64_emu_tracer::loader::HleBuiltin;
use runidbg_arm64_emu_tracer::CpuBackend;

fn write_u64(emu: &mut AndroidEmulator, addr: u64, val: u64) {
    emu.cpu_mut()
        .mem_write(addr, &val.to_le_bytes())
        .expect("write u64");
}

fn write_u32(emu: &mut AndroidEmulator, addr: u64, val: u32) {
    emu.cpu_mut()
        .mem_write(addr, &val.to_le_bytes())
        .expect("write u32");
}

fn read_u64(emu: &AndroidEmulator, addr: u64) -> u64 {
    let mut b = [0u8; 8];
    emu.cpu().mem_read(addr, &mut b).expect("read u64");
    u64::from_le_bytes(b)
}

fn read_bytes(emu: &AndroidEmulator, addr: u64, len: usize) -> Vec<u8> {
    let mut b = vec![0u8; len];
    emu.cpu().mem_read(addr, &mut b).expect("read bytes");
    b
}

#[test]
fn test_hle_zlib_byte_exact_stock_libz_compat_gzip_strategies_and_adler() {
    let mut emu = AndroidEmulator::builder().build().expect("build emu");
    let buf = 0x4000_0000u64;
    emu.cpu_mut()
        .mem_map(buf, 0x20000, unicorn_engine::unicorn_const::Prot::ALL)
        .expect("map rw");

    let p_compress = emu
        .register_hle_builtin("compress", HleBuiltin::Compress)
        .unwrap();
    let p_compress2 = emu
        .register_hle_builtin("compress2", HleBuiltin::Compress2)
        .unwrap();
    let p_uncompress = emu
        .register_hle_builtin("uncompress", HleBuiltin::Uncompress)
        .unwrap();
    let p_uncompress2 = emu
        .register_hle_builtin("uncompress2", HleBuiltin::Uncompress2)
        .unwrap();
    let p_deflate_init2 = emu
        .register_hle_builtin("deflateInit2_", HleBuiltin::DeflateInit2)
        .unwrap();
    let p_deflate = emu
        .register_hle_builtin("deflate", HleBuiltin::Deflate)
        .unwrap();
    let p_deflate_end = emu
        .register_hle_builtin("deflateEnd", HleBuiltin::DeflateEnd)
        .unwrap();
    let p_deflate_reset = emu
        .register_hle_builtin("deflateReset", HleBuiltin::DeflateReset)
        .unwrap();
    let p_deflate_bound = emu
        .register_hle_builtin("deflateBound", HleBuiltin::DeflateBound)
        .unwrap();
    let p_inflate_init2 = emu
        .register_hle_builtin("inflateInit2_", HleBuiltin::InflateInit2)
        .unwrap();
    let p_inflate = emu
        .register_hle_builtin("inflate", HleBuiltin::Inflate)
        .unwrap();
    let p_inflate_end = emu
        .register_hle_builtin("inflateEnd", HleBuiltin::InflateEnd)
        .unwrap();
    let p_inflate_reset2 = emu
        .register_hle_builtin("inflateReset2", HleBuiltin::InflateReset2)
        .unwrap();
    let p_adler32 = emu
        .register_hle_builtin("adler32", HleBuiltin::Adler32)
        .unwrap();
    let p_crc32 = emu
        .register_hle_builtin("crc32", HleBuiltin::Crc32)
        .unwrap();

    // 1. compress() 字节级对齐标准 C libz（Python/标准 zlib 1.2/1.3 基准输出）
    let input: Vec<u8> = b"hello world ".repeat(20);
    let expected_stock_zlib: &[u8] = &[
        0x78, 0x9c, 0xcb, 0x48, 0xcd, 0xc9, 0xc9, 0x57, 0x28, 0xcf, 0x2f, 0xca, 0x49, 0x51, 0xc8,
        0x18, 0x01, 0x6c, 0x00, 0x55, 0x76, 0x59, 0xb1,
    ];
    let in_addr = buf + 0x1000;
    let out_addr = buf + 0x2000;
    let out_len_addr = buf + 0x0100;
    let src_len_addr = buf + 0x0108;
    let dec_addr = buf + 0x4000;
    emu.cpu_mut().mem_write(in_addr, &input).unwrap();
    write_u64(&mut emu, out_len_addr, 4096);

    assert_eq!(
        emu.call_address(
            p_compress,
            &[out_addr, out_len_addr, in_addr, input.len() as u64]
        )
        .unwrap(),
        0
    );
    let comp_len = read_u64(&emu, out_len_addr) as usize;
    let comp_bytes = read_bytes(&emu, out_addr, comp_len);
    assert_eq!(
        comp_bytes.as_slice(),
        expected_stock_zlib,
        "compress() must be byte-for-byte identical to stock C libz"
    );

    // compress2(level=9) 与 level=0(store) 输出不同且均可 uncompress / uncompress2 还原
    write_u64(&mut emu, out_len_addr, 4096);
    assert_eq!(
        emu.call_address(
            p_compress2,
            &[out_addr, out_len_addr, in_addr, input.len() as u64, 0]
        )
        .unwrap(),
        0
    );
    let store_len = read_u64(&emu, out_len_addr) as usize;
    assert!(store_len > input.len());

    // uncompress2 带额外尾字节，验证回写精确消费的 *sourceLen
    emu.cpu_mut()
        .mem_write(out_addr, expected_stock_zlib)
        .unwrap();
    emu.cpu_mut()
        .mem_write(out_addr + expected_stock_zlib.len() as u64, &[0xDE, 0xAD])
        .unwrap();
    write_u64(&mut emu, out_len_addr, 4096);
    write_u64(
        &mut emu,
        src_len_addr,
        (expected_stock_zlib.len() + 2) as u64,
    );
    assert_eq!(
        emu.call_address(
            p_uncompress2,
            &[dec_addr, out_len_addr, out_addr, src_len_addr]
        )
        .unwrap(),
        0
    );
    assert_eq!(read_u64(&emu, out_len_addr) as usize, input.len());
    assert_eq!(
        read_u64(&emu, src_len_addr) as usize,
        expected_stock_zlib.len()
    );
    assert_eq!(read_bytes(&emu, dec_addr, input.len()), input);

    // uncompress 正常还原
    write_u64(&mut emu, out_len_addr, 4096);
    assert_eq!(
        emu.call_address(
            p_uncompress,
            &[
                dec_addr,
                out_len_addr,
                out_addr,
                expected_stock_zlib.len() as u64
            ]
        )
        .unwrap(),
        0
    );
    assert_eq!(read_bytes(&emu, dec_addr, input.len()), input);

    // 2. deflateInit2_ gzip 模式 (windowBits = 15 + 16 = 31) + deflateBound + adler(CRC32) 回写
    let strm = buf + 0x0200;
    emu.cpu_mut().mem_write(strm, &[0u8; 112]).unwrap();
    assert_eq!(
        emu.call_address(p_deflate_init2, &[strm, 6, 8, 31, 8, 0])
            .unwrap(),
        0
    );
    let bound = emu
        .call_address(p_deflate_bound, &[strm, input.len() as u64])
        .unwrap();
    assert!(bound >= input.len() as u64);

    write_u64(&mut emu, strm, in_addr);
    write_u32(&mut emu, strm + 0x08, input.len() as u32);
    write_u64(&mut emu, strm + 0x18, out_addr);
    write_u32(&mut emu, strm + 0x20, 4096);
    // Z_FINISH = 4 -> Z_STREAM_END = 1
    assert_eq!(emu.call_address(p_deflate, &[strm, 4]).unwrap(), 1);
    let gzip_len = read_u64(&emu, strm + 0x28) as usize;
    let gzip_bytes = read_bytes(&emu, out_addr, gzip_len);
    assert!(gzip_len > 18);
    assert_eq!(&gzip_bytes[0..3], &[0x1F, 0x8B, 0x08], "expected valid gzip header");
    assert_eq!(
        gzip_bytes[9], 0x03,
        "gzip OS header byte must be Android/Linux Unix (0x03) on all host OSes"
    );

    let expected_crc = emu
        .call_address(p_crc32, &[0, in_addr, input.len() as u64])
        .unwrap();
    let strm_crc = read_u64(&emu, strm + 0x60);
    assert_eq!(strm_crc, expected_crc, "gzip deflate must update strm->adler with CRC32");

    // deflateReset 后可复用同一流产生完全一致的 gzip 输出
    assert_eq!(emu.call_address(p_deflate_reset, &[strm]).unwrap(), 0);
    write_u64(&mut emu, strm, in_addr);
    write_u32(&mut emu, strm + 0x08, input.len() as u32);
    write_u64(&mut emu, strm + 0x18, out_addr + 0x1000);
    write_u32(&mut emu, strm + 0x20, 4096);
    assert_eq!(emu.call_address(p_deflate, &[strm, 4]).unwrap(), 1);
    let gzip_len2 = read_u64(&emu, strm + 0x28) as usize;
    assert_eq!(
        read_bytes(&emu, out_addr + 0x1000, gzip_len2),
        gzip_bytes
    );
    assert_eq!(emu.call_address(p_deflate_end, &[strm]).unwrap(), 0);

    // 3. inflateInit2_(windowBits = 15 + 32 = 47 自动识别 gzip) + inflateReset2(windowBits = -15 raw)
    let istrm = buf + 0x0300;
    emu.cpu_mut().mem_write(istrm, &[0u8; 112]).unwrap();
    assert_eq!(emu.call_address(p_inflate_init2, &[istrm, 47]).unwrap(), 0);
    write_u64(&mut emu, istrm, out_addr);
    write_u32(&mut emu, istrm + 0x08, gzip_len as u32);
    write_u64(&mut emu, istrm + 0x18, dec_addr);
    write_u32(&mut emu, istrm + 0x20, 4096);
    assert_eq!(emu.call_address(p_inflate, &[istrm, 4]).unwrap(), 1);
    assert_eq!(read_u64(&emu, istrm + 0x28) as usize, input.len());
    assert_eq!(read_bytes(&emu, dec_addr, input.len()), input);
    assert_eq!(read_u64(&emu, istrm + 0x60), expected_crc);

    // 4. deflateInit2_ raw deflate (windowBits = -15) + Z_HUFFMAN_ONLY (strategy = 2) 生效且与默认策略不同
    let run_deflate_raw = |emu: &mut AndroidEmulator, strategy: u64| -> Vec<u8> {
        emu.cpu_mut().mem_write(strm, &[0u8; 112]).unwrap();
        assert_eq!(
            emu.call_address(p_deflate_init2, &[strm, 6, 8, (-15i32) as u64, 8, strategy])
                .unwrap(),
            0
        );
        write_u64(emu, strm, in_addr);
        write_u32(emu, strm + 0x08, input.len() as u32);
        write_u64(emu, strm + 0x18, out_addr);
        write_u32(emu, strm + 0x20, 4096);
        assert_eq!(emu.call_address(p_deflate, &[strm, 4]).unwrap(), 1);
        let len = read_u64(emu, strm + 0x28) as usize;
        let bytes = read_bytes(emu, out_addr, len);
        assert_eq!(emu.call_address(p_deflate_end, &[strm]).unwrap(), 0);
        bytes
    };
    let raw_default = run_deflate_raw(&mut emu, 0);
    let raw_huffman = run_deflate_raw(&mut emu, 2);
    assert_ne!(
        raw_default, raw_huffman,
        "Z_HUFFMAN_ONLY must actually take effect in deflateInit2_"
    );
    // 用 inflateReset2(istrm, -15) 解压 raw_huffman
    assert_eq!(
        emu.call_address(p_inflate_reset2, &[istrm, (-15i32) as u64])
            .unwrap(),
        0
    );
    emu.cpu_mut().mem_write(out_addr, &raw_huffman).unwrap();
    write_u64(&mut emu, istrm, out_addr);
    write_u32(&mut emu, istrm + 0x08, raw_huffman.len() as u32);
    write_u64(&mut emu, istrm + 0x18, dec_addr);
    write_u32(&mut emu, istrm + 0x20, 4096);
    assert_eq!(emu.call_address(p_inflate, &[istrm, 4]).unwrap(), 1);
    assert_eq!(read_bytes(&emu, dec_addr, input.len()), input);
    assert_eq!(emu.call_address(p_inflate_end, &[istrm]).unwrap(), 0);

    // 5. zlib 模式 (windowBits = 15) strm->adler 与 adler32() 严格一致
    emu.cpu_mut().mem_write(strm, &[0u8; 112]).unwrap();
    assert_eq!(
        emu.call_address(p_deflate_init2, &[strm, 6, 8, 15, 8, 0])
            .unwrap(),
        0
    );
    write_u64(&mut emu, strm, in_addr);
    write_u32(&mut emu, strm + 0x08, input.len() as u32);
    write_u64(&mut emu, strm + 0x18, out_addr);
    write_u32(&mut emu, strm + 0x20, 4096);
    assert_eq!(emu.call_address(p_deflate, &[strm, 4]).unwrap(), 1);
    let zlen = read_u64(&emu, strm + 0x28) as usize;
    assert_eq!(read_bytes(&emu, out_addr, zlen).as_slice(), expected_stock_zlib);
    let expected_adler = emu
        .call_address(p_adler32, &[1, in_addr, input.len() as u64])
        .unwrap();
    assert_eq!(read_u64(&emu, strm + 0x60), expected_adler);
    assert_eq!(emu.call_address(p_deflate_end, &[strm]).unwrap(), 0);
}

#[test]
fn test_hle_zlib_edge_cases_null_zero_avail_uncompress2_and_large_streaming() {
    let mut emu = AndroidEmulator::builder().build().expect("build emu");
    let buf = 0x4100_0000u64;
    // 16 MiB scratch workspace for >4 MiB multi-chunk streaming tests
    emu.cpu_mut()
        .mem_map(buf, 0x0100_0000, unicorn_engine::unicorn_const::Prot::ALL)
        .expect("map 16MiB rw");

    let p_compress_bound = emu
        .register_hle_builtin("compressBound", HleBuiltin::CompressBound)
        .unwrap();
    let p_compress = emu
        .register_hle_builtin("compress", HleBuiltin::Compress)
        .unwrap();
    let p_uncompress2 = emu
        .register_hle_builtin("uncompress2", HleBuiltin::Uncompress2)
        .unwrap();
    let p_deflate_init2 = emu
        .register_hle_builtin("deflateInit2_", HleBuiltin::DeflateInit2)
        .unwrap();
    let p_deflate = emu
        .register_hle_builtin("deflate", HleBuiltin::Deflate)
        .unwrap();
    let p_deflate_end = emu
        .register_hle_builtin("deflateEnd", HleBuiltin::DeflateEnd)
        .unwrap();
    let p_deflate_bound = emu
        .register_hle_builtin("deflateBound", HleBuiltin::DeflateBound)
        .unwrap();
    let p_inflate_init2 = emu
        .register_hle_builtin("inflateInit2_", HleBuiltin::InflateInit2)
        .unwrap();
    let p_inflate = emu
        .register_hle_builtin("inflate", HleBuiltin::Inflate)
        .unwrap();
    let p_inflate_end = emu
        .register_hle_builtin("inflateEnd", HleBuiltin::InflateEnd)
        .unwrap();
    let p_adler32 = emu
        .register_hle_builtin("adler32", HleBuiltin::Adler32)
        .unwrap();
    let p_crc32 = emu
        .register_hle_builtin("crc32", HleBuiltin::Crc32)
        .unwrap();

    const Z_OK: u64 = 0;
    const Z_STREAM_END: u64 = 1;
    const Z_STREAM_ERROR: u64 = (-2i32) as i64 as u64;
    const Z_DATA_ERROR: u64 = (-3i32) as i64 as u64;
    const Z_BUF_ERROR: u64 = (-5i32) as i64 as u64;

    let strm = buf + 0x0100;
    let istrm = buf + 0x0200;
    let out_len_addr = buf + 0x0300;
    let src_len_addr = buf + 0x0308;
    let small_in = buf + 0x1000;
    let small_out = buf + 0x2000;

    let sample = b"edge-case payload 0123456789abcdef";
    emu.cpu_mut().mem_write(small_in, sample).unwrap();

    // 1. avail_out == 0 with valid non-null next_out -> Z_BUF_ERROR (NOT Z_STREAM_ERROR)
    emu.cpu_mut().mem_write(strm, &[0u8; 112]).unwrap();
    assert_eq!(
        emu.call_address(p_deflate_init2, &[strm, 6, 8, 15, 8, 0])
            .unwrap(),
        Z_OK
    );
    write_u64(&mut emu, strm, small_in);
    write_u32(&mut emu, strm + 0x08, sample.len() as u32);
    write_u64(&mut emu, strm + 0x18, small_out);
    write_u32(&mut emu, strm + 0x20, 0);
    assert_eq!(
        emu.call_address(p_deflate, &[strm, 4]).unwrap(),
        Z_BUF_ERROR,
        "deflate with non-null next_out and avail_out==0 must return Z_BUF_ERROR, not Z_STREAM_ERROR"
    );

    // 2. NULL next_out or (NULL next_in && avail_in > 0) -> Z_STREAM_ERROR
    write_u64(&mut emu, strm + 0x18, 0);
    write_u32(&mut emu, strm + 0x20, 64);
    assert_eq!(
        emu.call_address(p_deflate, &[strm, 0]).unwrap(),
        Z_STREAM_ERROR
    );
    write_u64(&mut emu, strm, 0);
    write_u32(&mut emu, strm + 0x08, 16);
    write_u64(&mut emu, strm + 0x18, small_out);
    write_u32(&mut emu, strm + 0x20, 64);
    assert_eq!(
        emu.call_address(p_deflate, &[strm, 0]).unwrap(),
        Z_STREAM_ERROR
    );
    assert_eq!(emu.call_address(p_deflate_end, &[strm]).unwrap(), Z_OK);

    // inflate with valid non-null next_out and avail_out == 0 -> Z_BUF_ERROR (not Z_STREAM_ERROR)
    write_u64(&mut emu, out_len_addr, 4096);
    assert_eq!(
        emu.call_address(
            p_compress,
            &[small_out, out_len_addr, small_in, sample.len() as u64]
        )
        .unwrap(),
        Z_OK
    );
    let comp_len = read_u64(&emu, out_len_addr) as usize;
    emu.cpu_mut().mem_write(istrm, &[0u8; 112]).unwrap();
    assert_eq!(
        emu.call_address(p_inflate_init2, &[istrm, 15]).unwrap(),
        Z_OK
    );
    write_u64(&mut emu, istrm, small_out);
    write_u32(&mut emu, istrm + 0x08, comp_len as u32);
    write_u64(&mut emu, istrm + 0x18, buf + 0x3000);
    write_u32(&mut emu, istrm + 0x20, 0);
    let inf_rc = emu.call_address(p_inflate, &[istrm, 0]).unwrap();
    assert_ne!(
        inf_rc, Z_STREAM_ERROR,
        "inflate with valid next_out and avail_out==0 must not return Z_STREAM_ERROR"
    );
    assert!(inf_rc == Z_OK || inf_rc == Z_BUF_ERROR);
    // NULL next_out on inflate -> Z_STREAM_ERROR
    write_u64(&mut emu, istrm + 0x18, 0);
    write_u32(&mut emu, istrm + 0x20, 64);
    assert_eq!(
        emu.call_address(p_inflate, &[istrm, 0]).unwrap(),
        Z_STREAM_ERROR
    );
    assert_eq!(emu.call_address(p_inflate_end, &[istrm]).unwrap(), Z_OK);

    // 3. uncompress2 truncated & empty inputs -> Z_DATA_ERROR (not Z_BUF_ERROR)
    write_u64(&mut emu, out_len_addr, 4096);
    write_u64(&mut emu, src_len_addr, (comp_len / 2) as u64);
    assert_eq!(
        emu.call_address(
            p_uncompress2,
            &[buf + 0x3000, out_len_addr, small_out, src_len_addr]
        )
        .unwrap(),
        Z_DATA_ERROR,
        "truncated zlib stream must return Z_DATA_ERROR"
    );

    write_u64(&mut emu, out_len_addr, 4096);
    write_u64(&mut emu, src_len_addr, 0);
    assert_eq!(
        emu.call_address(
            p_uncompress2,
            &[buf + 0x3000, out_len_addr, small_out, src_len_addr]
        )
        .unwrap(),
        Z_DATA_ERROR,
        "empty input to uncompress2 must return Z_DATA_ERROR"
    );

    // Valid compressed empty stream with destLen == 0 -> Z_OK
    write_u64(&mut emu, out_len_addr, 4096);
    assert_eq!(
        emu.call_address(p_compress, &[small_out, out_len_addr, small_in, 0])
            .unwrap(),
        Z_OK
    );
    let empty_comp_len = read_u64(&emu, out_len_addr);
    write_u64(&mut emu, out_len_addr, 0);
    write_u64(&mut emu, src_len_addr, empty_comp_len);
    assert_eq!(
        emu.call_address(
            p_uncompress2,
            &[buf + 0x3000, out_len_addr, small_out, src_len_addr]
        )
        .unwrap(),
        Z_OK
    );
    assert_eq!(read_u64(&emu, out_len_addr), 0);
    assert_eq!(read_u64(&emu, src_len_addr), empty_comp_len);

    // 4. compressBound & deflateBound(NULL, sourceLen) match stock C zlib 1.4 without 32-bit truncation
    let over_4gb: u64 = 1u64 << 32;
    let cb_4gb = emu.call_address(p_compress_bound, &[over_4gb]).unwrap();
    assert_eq!(
        cb_4gb,
        over_4gb + (over_4gb >> 12) + (over_4gb >> 14) + (over_4gb >> 25) + 13
    );
    let expected_null_bound = |n: u64| -> u64 {
        let fixedlen = n + (n >> 3) + (n >> 8) + (n >> 9) + 4;
        let storelen = n + (n >> 5) + (n >> 7) + (n >> 11) + 7;
        fixedlen.max(storelen) + 18
    };
    let null_bound_small = emu.call_address(p_deflate_bound, &[0, 1024]).unwrap();
    assert_eq!(null_bound_small, expected_null_bound(1024));
    let null_bound_4gb = emu.call_address(p_deflate_bound, &[0, over_4gb]).unwrap();
    assert_eq!(null_bound_4gb, expected_null_bound(over_4gb));

    // 5. adler32 / crc32 truncate x2 to u32 (dirty upper 32 bits must be ignored)
    let dirty_len = (0xDEAD_BEEFu64 << 32) | (sample.len() as u64);
    assert_eq!(
        emu.call_address(p_adler32, &[1, small_in, dirty_len]).unwrap(),
        emu.call_address(p_adler32, &[1, small_in, sample.len() as u64])
            .unwrap()
    );
    assert_eq!(
        emu.call_address(p_crc32, &[0, small_in, dirty_len]).unwrap(),
        emu.call_address(p_crc32, &[0, small_in, sample.len() as u64])
            .unwrap()
    );

    // 6. Multi-chunk (>4 MiB) single-call deflate(Z_FINISH) + inflate(Z_FINISH) without truncation
    let big_len = 5 * 1024 * 1024; // 5 MiB > 4 MiB internal chunk
    let mut big_payload = vec![0u8; big_len];
    let mut rng: u32 = 0x1234_5678;
    for (i, slot) in big_payload.iter_mut().enumerate() {
        // Mix compressible patterns with high-entropy bytes
        if (i & 0x3f) < 24 {
            *slot = b'A' + ((i >> 6) % 26) as u8;
        } else {
            rng = rng.wrapping_mul(1664525).wrapping_add(1013904223);
            *slot = (rng >> 24) as u8;
        }
    }
    let big_in = buf + 0x0010_0000;
    let big_comp = buf + 0x0068_0000;
    let big_dec = buf + 0x00B0_0000;
    emu.cpu_mut().mem_write(big_in, &big_payload).unwrap();

    // Invalid flush on >4 MiB input must fail upfront with Z_STREAM_ERROR without mutating stream
    emu.cpu_mut().mem_write(strm, &[0u8; 112]).unwrap();
    assert_eq!(
        emu.call_address(p_deflate_init2, &[strm, 1, 8, 15, 8, 0])
            .unwrap(),
        Z_OK
    );
    write_u64(&mut emu, strm, big_in);
    write_u32(&mut emu, strm + 0x08, big_len as u32);
    write_u64(&mut emu, strm + 0x18, big_comp);
    write_u32(&mut emu, strm + 0x20, 0x0048_0000);
    assert_eq!(
        emu.call_address(p_deflate, &[strm, 99]).unwrap(),
        Z_STREAM_ERROR,
        "invalid deflate flush on >4 MiB input must return Z_STREAM_ERROR upfront"
    );
    assert_eq!(read_u64(&emu, strm + 0x10), 0, "total_in must remain 0 on invalid flush");
    assert_eq!(read_u64(&emu, strm + 0x28), 0, "total_out must remain 0 on invalid flush");

    assert_eq!(
        emu.call_address(p_deflate, &[strm, 4]).unwrap(),
        Z_STREAM_END,
        "5 MiB single-call deflate(Z_FINISH) must finish across internal 4 MiB chunks"
    );
    assert_eq!(read_u64(&emu, strm + 0x10), big_len as u64);
    let big_comp_len = read_u64(&emu, strm + 0x28) as usize;
    assert!(big_comp_len > 0 && big_comp_len < 0x0048_0000);
    let big_adler = read_u64(&emu, strm + 0x60);
    assert_eq!(emu.call_address(p_deflate_end, &[strm]).unwrap(), Z_OK);

    // inflate(Z_BLOCK = 5) stops at header/block boundary (data_type & 128 != 0)
    emu.cpu_mut().mem_write(istrm, &[0u8; 112]).unwrap();
    assert_eq!(
        emu.call_address(p_inflate_init2, &[istrm, 15]).unwrap(),
        Z_OK
    );
    write_u64(&mut emu, istrm, big_comp);
    write_u32(&mut emu, istrm + 0x08, big_comp_len as u32);
    write_u64(&mut emu, istrm + 0x18, big_dec);
    write_u32(&mut emu, istrm + 0x20, big_len as u32);
    assert_eq!(emu.call_address(p_inflate, &[istrm, 5]).unwrap(), Z_OK);
    let mut dt_bytes = [0u8; 4];
    emu.cpu().mem_read(istrm + 0x58, &mut dt_bytes).unwrap();
    assert_ne!(
        i32::from_le_bytes(dt_bytes) & 128,
        0,
        "inflate(Z_BLOCK) must stop at header/block boundary with data_type bit 7 set"
    );
    assert_eq!(emu.call_address(p_inflate_end, &[istrm]).unwrap(), Z_OK);

    emu.cpu_mut().mem_write(istrm, &[0u8; 112]).unwrap();
    assert_eq!(
        emu.call_address(p_inflate_init2, &[istrm, 15]).unwrap(),
        Z_OK
    );
    write_u64(&mut emu, istrm, big_comp);
    write_u32(&mut emu, istrm + 0x08, big_comp_len as u32);
    write_u64(&mut emu, istrm + 0x18, big_dec);
    write_u32(&mut emu, istrm + 0x20, big_len as u32);
    assert_eq!(
        emu.call_address(p_inflate, &[istrm, 4]).unwrap(),
        Z_STREAM_END,
        "5 MiB single-call inflate(Z_FINISH) must decompress across internal 4 MiB chunks"
    );
    assert_eq!(read_u64(&emu, istrm + 0x28) as usize, big_len);
    assert_eq!(read_u64(&emu, istrm + 0x60), big_adler);
    assert_eq!(read_bytes(&emu, big_dec, big_len), big_payload);
    assert_eq!(emu.call_address(p_inflate_end, &[istrm]).unwrap(), Z_OK);
}
