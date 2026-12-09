fn main() {
    println!("cargo:rerun-if-changed=third_party/zlib");
    println!("cargo:rerun-if-env-changed=MACOSX_DEPLOYMENT_TARGET");

    let target = std::env::var("TARGET").unwrap_or_default();
    let mut cfg = cc::Build::new();
    cfg.warnings(false)
        .include("third_party/zlib")
        .define("Z_PREFIX", None)
        .define("STDC", None)
        .file("third_party/zlib/adler32.c")
        .file("third_party/zlib/compress.c")
        .file("third_party/zlib/crc32.c")
        .file("third_party/zlib/deflate.c")
        .file("third_party/zlib/inffast.c")
        .file("third_party/zlib/inflate.c")
        .file("third_party/zlib/inftrees.c")
        .file("third_party/zlib/trees.c")
        .file("third_party/zlib/uncompr.c")
        .file("third_party/zlib/zutil.c");

    if !target.contains("windows") {
        cfg.define("_LARGEFILE64_SOURCE", None);
        cfg.flag_if_supported("-fvisibility=hidden");
    }

    cfg.compile("runidbg_stock_zlib");
}
