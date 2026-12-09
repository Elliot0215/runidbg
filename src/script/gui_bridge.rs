//! MCP ↔ macOS `RunidbgInspector.app` 本地实时事件桥（Unix Domain Socket + NDJSON）
//!
//! - GUI 未运行时所有广播均为微秒级 best-effort 空操作，零阻塞、零报错；
//! - 发送端经有界后台通道异步投递（满则丢弃），绝不阻塞 MCP worker；
//! - 连接前强制校验非符号链接、socket 类型、同 UID、权限 `0600` 及 peer euid。

use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};

#[cfg(unix)]
use std::io::{Read, Write};
#[cfg(unix)]
use std::os::unix::fs::{FileTypeExt, MetadataExt};
#[cfg(unix)]
use std::os::unix::io::AsRawFd;
#[cfg(unix)]
use std::os::unix::net::UnixStream;
#[cfg(unix)]
use std::sync::mpsc::{self, SyncSender};
#[cfg(unix)]
use std::sync::OnceLock;
#[cfg(unix)]
use std::time::{Duration, Instant};

#[cfg(unix)]
const MAX_OUTBOUND_EVENT_BYTES: usize = 4 * 1024 * 1024;
#[cfg(unix)]
const MAX_CONTEXT_REPLY_BYTES: usize = 512 * 1024;
const MAX_TAINT_STEPS_FORWARD: usize = 500;
const MAX_CODE_FORWARD_BYTES: usize = 512 * 1024;

/// 返回本机 GUI 事件桥 Unix Domain Socket 路径（优先 `RUNIDBG_GUI_SOCK`，默认 `~/.runidbg/inspector.sock`）
pub fn gui_socket_path() -> Option<PathBuf> {
    if let Ok(custom) = std::env::var("RUNIDBG_GUI_SOCK") {
        let trimmed = custom.trim();
        if !trimmed.is_empty() {
            return Some(PathBuf::from(trimmed));
        }
    }
    let home = std::env::var_os("HOME")?;
    Some(PathBuf::from(home).join(".runidbg").join("inspector.sock"))
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn truncate_utf8_chars(s: &str, max_chars: usize) -> String {
    let mut iter = s.chars();
    let head: String = iter.by_ref().take(max_chars).collect();
    if iter.next().is_some() {
        format!("{head}…")
    } else {
        head
    }
}

fn truncate_utf8_bytes(s: &str, max_bytes: usize, suffix: &str) -> String {
    if s.len() <= max_bytes {
        return s.to_string();
    }
    let mut end = max_bytes;
    while end > 0 && !s.is_char_boundary(end) {
        end -= 1;
    }
    format!("{}{suffix}", &s[..end])
}

#[cfg(unix)]
unsafe extern "C" {
    fn geteuid() -> u32;
    #[cfg(any(
        target_os = "macos",
        target_os = "freebsd",
        target_os = "openbsd",
        target_os = "netbsd"
    ))]
    fn getpeereid(fd: std::ffi::c_int, euid: *mut u32, egid: *mut u32) -> std::ffi::c_int;
    #[cfg(all(
        target_os = "linux",
        any(
            target_arch = "x86_64",
            target_arch = "aarch64",
            target_arch = "arm",
            target_arch = "x86",
            target_arch = "riscv64"
        )
    ))]
    fn getsockopt(
        sockfd: std::ffi::c_int,
        level: std::ffi::c_int,
        optname: std::ffi::c_int,
        optval: *mut std::ffi::c_void,
        optlen: *mut u32,
    ) -> std::ffi::c_int;
}

#[cfg(unix)]
fn verify_peer_uid(stream: &UnixStream, my_uid: u32) -> bool {
    #[cfg(any(
        target_os = "macos",
        target_os = "freebsd",
        target_os = "openbsd",
        target_os = "netbsd"
    ))]
    {
        let mut peer_uid: u32 = 0;
        let mut peer_gid: u32 = 0;
        let rc = unsafe { getpeereid(stream.as_raw_fd(), &mut peer_uid, &mut peer_gid) };
        rc == 0 && peer_uid == my_uid
    }
    #[cfg(all(
        target_os = "linux",
        any(
            target_arch = "x86_64",
            target_arch = "aarch64",
            target_arch = "arm",
            target_arch = "x86",
            target_arch = "riscv64"
        )
    ))]
    {
        #[repr(C)]
        struct UCred {
            pid: i32,
            uid: u32,
            gid: u32,
        }
        const SOL_SOCKET: std::ffi::c_int = 1;
        const SO_PEERCRED: std::ffi::c_int = 17;
        let mut cred = UCred {
            pid: 0,
            uid: u32::MAX,
            gid: u32::MAX,
        };
        let mut len = std::mem::size_of::<UCred>() as u32;
        let rc = unsafe {
            getsockopt(
                stream.as_raw_fd(),
                SOL_SOCKET,
                SO_PEERCRED,
                (&mut cred as *mut UCred).cast::<std::ffi::c_void>(),
                &mut len,
            )
        };
        rc == 0 && len as usize == std::mem::size_of::<UCred>() && cred.uid == my_uid
    }
    #[cfg(not(any(
        target_os = "macos",
        target_os = "freebsd",
        target_os = "openbsd",
        target_os = "netbsd",
        all(
            target_os = "linux",
            any(
                target_arch = "x86_64",
                target_arch = "aarch64",
                target_arch = "arm",
                target_arch = "x86",
                target_arch = "riscv64"
            )
        )
    )))]
    {
        let _ = (stream, my_uid);
        false
    }
}

#[cfg(unix)]
fn connect_verified_gui_socket() -> Option<UnixStream> {
    let path = gui_socket_path()?;
    let my_uid = unsafe { geteuid() };

    // 校验父目录必须为同 UID 拥有的非组/他写目录（防 /tmp 符号链接掉包 TOCTOU）
    let parent = path.parent()?;
    let pmeta = std::fs::symlink_metadata(parent).ok()?;
    if pmeta.file_type().is_symlink()
        || !pmeta.file_type().is_dir()
        || pmeta.uid() != my_uid
        || (pmeta.mode() & 0o022) != 0
    {
        return None;
    }

    let meta = std::fs::symlink_metadata(&path).ok()?;
    let ft = meta.file_type();
    if ft.is_symlink() || !ft.is_socket() || meta.uid() != my_uid || (meta.mode() & 0o077) != 0 {
        return None;
    }
    let pre_dev = meta.dev();
    let pre_ino = meta.ino();

    let stream = UnixStream::connect(&path).ok()?;
    if !verify_peer_uid(&stream, my_uid) {
        return None;
    }

    // 连接后复核路径 inode/dev 未被并发掉包
    let post = std::fs::symlink_metadata(&path).ok()?;
    if post.file_type().is_symlink()
        || !post.file_type().is_socket()
        || post.uid() != my_uid
        || (post.mode() & 0o077) != 0
        || post.dev() != pre_dev
        || post.ino() != pre_ino
    {
        return None;
    }
    Some(stream)
}

#[cfg(unix)]
fn write_line_to_gui(line: &str) -> bool {
    if line.len() > MAX_OUTBOUND_EVENT_BYTES {
        return false;
    }
    let Some(mut stream) = connect_verified_gui_socket() else {
        return false;
    };
    let _ = stream.set_write_timeout(Some(Duration::from_millis(150)));
    stream.write_all(line.as_bytes()).is_ok()
}

#[cfg(unix)]
fn async_event_sender() -> &'static SyncSender<String> {
    static SENDER: OnceLock<SyncSender<String>> = OnceLock::new();
    SENDER.get_or_init(|| {
        let (tx, rx) = mpsc::sync_channel::<String>(64);
        let _ = std::thread::Builder::new()
            .name("runidbg-gui-bridge".into())
            .spawn(move || {
                while let Ok(line) = rx.recv() {
                    let _ = write_line_to_gui(&line);
                }
            });
        tx
    })
}

/// 异步非阻塞投递单行 NDJSON 事件到 GUI（有界队列，绝不阻塞 MCP worker）
#[cfg(unix)]
pub fn send_event_async(event: &Value) {
    let Ok(mut line) = serde_json::to_string(event) else {
        return;
    };
    line.push('\n');
    if line.len() <= MAX_OUTBOUND_EVENT_BYTES {
        let _ = async_event_sender().try_send(line);
    }
}

#[cfg(not(unix))]
pub fn send_event_async(_event: &Value) {}

/// 同步投递单行事件并返回是否送达（供显式 `gui_annotate` 工具返回 `delivered`）
#[cfg(unix)]
pub fn send_event_sync(event: &Value) -> bool {
    let Ok(mut line) = serde_json::to_string(event) else {
        return false;
    };
    line.push('\n');
    write_line_to_gui(&line)
}

#[cfg(not(unix))]
pub fn send_event_sync(_event: &Value) -> bool {
    false
}

/// 同步向 GUI 请求当前用户聚焦的 Trace / 指令 / 内存选区 / 书签上下文（带字节上限与总截止时间）
#[cfg(unix)]
pub fn query_context() -> Value {
    let Some(path) = gui_socket_path() else {
        return json!({
            "connected": false,
            "message": "无法解析 GUI socket 路径"
        });
    };
    let Some(mut stream) = connect_verified_gui_socket() else {
        return json!({
            "connected": false,
            "socketPath": path.display().to_string(),
            "message": "RunidbgInspector GUI 当前未运行"
        });
    };
    let deadline = Instant::now() + Duration::from_millis(600);
    let _ = stream.set_write_timeout(Some(Duration::from_millis(150)));
    if stream.write_all(b"{\"type\":\"get_context\"}\n").is_err() {
        return json!({ "connected": false, "message": "向 GUI 发送请求失败" });
    }
    let mut buf: Vec<u8> = Vec::with_capacity(4096);
    let mut chunk = [0u8; 4096];
    let mut got_newline = false;
    loop {
        let rem = deadline.saturating_duration_since(Instant::now());
        if rem.is_zero() {
            return json!({ "connected": false, "message": "GUI 响应超时" });
        }
        let _ = stream.set_read_timeout(Some(rem));
        let room = MAX_CONTEXT_REPLY_BYTES.saturating_sub(buf.len());
        if room == 0 {
            break;
        }
        let to_read = room.min(chunk.len());
        match stream.read(&mut chunk[..to_read]) {
            Ok(0) => break,
            Ok(n) => {
                if let Some(pos) = chunk[..n].iter().position(|&b| b == b'\n') {
                    buf.extend_from_slice(&chunk[..pos]);
                    got_newline = true;
                    break;
                }
                buf.extend_from_slice(&chunk[..n]);
            }
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => {
                return json!({
                    "connected": false,
                    "message": "GUI 未在超时时间内返回上下文"
                });
            }
        }
    }
    if buf.is_empty() && !got_newline {
        return json!({
            "connected": false,
            "message": "GUI 未在超时时间内返回上下文"
        });
    }
    let resp_line = String::from_utf8_lossy(&buf);
    let trimmed = resp_line.trim();
    serde_json::from_str(trimmed).unwrap_or_else(|_| {
        json!({
            "connected": true,
            "raw": truncate_utf8_chars(trimmed, 256)
        })
    })
}

#[cfg(not(unix))]
pub fn query_context() -> Value {
    json!({
        "connected": false,
        "message": "当前平台不支持 Unix Domain Socket GUI 联动"
    })
}

fn is_trace_related_tool(name: &str) -> bool {
    matches!(
        name,
        "trace_inspect"
            | "trace_funcs"
            | "trace_calltree"
            | "trace_strings"
            | "trace_crypto_scan"
            | "trace_mem"
            | "trace_query"
            | "trace_taint"
            | "trace_decompile"
            | "trace_diff"
            | "trace_vm_analyze"
    )
}

fn resolve_abs_path(raw: &str, base_dir: &Path) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.contains('\0') {
        return None;
    }

    let resolve_candidate = |candidate: &str| -> Option<String> {
        let p = Path::new(candidate);
        if p.is_absolute() {
            let canon = std::fs::canonicalize(p).ok()?;
            return Some(canon.to_string_lossy().into_owned());
        }
        let full = base_dir.join(p);
        let canon = std::fs::canonicalize(&full).ok()?;
        let canon_base = std::fs::canonicalize(base_dir).ok()?;
        if !canon.starts_with(&canon_base) {
            return None;
        }
        Some(canon.to_string_lossy().into_owned())
    };

    // 优先尝试完整路径（保留文件名中合法的 '@' 字符）
    if let Some(found) = resolve_candidate(trimmed) {
        return Some(found);
    }

    // 兼容 "path/to/foo.so@0x74e6b00000" 格式（要求 @ 后为合法十六进制或十进制数字）
    if let Some((p, suffix)) = trimmed.rsplit_once('@') {
        let valid_suffix = if let Some(hex) =
            suffix.strip_prefix("0x").or_else(|| suffix.strip_prefix("0X"))
        {
            !hex.is_empty() && hex.bytes().all(|b| b.is_ascii_hexdigit())
        } else {
            !suffix.is_empty() && suffix.bytes().all(|b| b.is_ascii_digit())
        };
        if valid_suffix && !p.is_empty() {
            return resolve_candidate(p);
        }
    }
    None
}

fn extract_trace_path(args: &Value, payload: Option<&Value>, base_dir: &Path) -> Option<String> {
    for key in ["idxPath", "tracePath", "idxPathA"] {
        if let Some(s) = args.get(key).and_then(Value::as_str) {
            if let Some(abs) = resolve_abs_path(s, base_dir) {
                return Some(abs);
            }
        }
    }
    if let Some(p) = payload {
        for key in ["idxPath", "tracePath", "archivePath", "path"] {
            if let Some(s) = p.get(key).and_then(Value::as_str) {
                if let Some(abs) = resolve_abs_path(s, base_dir) {
                    return Some(abs);
                }
            }
        }
    }
    None
}

fn extract_elf_paths(args: &Value, base_dir: &Path) -> Vec<String> {
    let mut out = Vec::new();
    if let Some(arr) = args.get("elfPaths").and_then(Value::as_array) {
        for v in arr {
            if let Some(s) = v.as_str() {
                if let Some(abs) = resolve_abs_path(s, base_dir) {
                    if !out.contains(&abs) {
                        out.push(abs);
                    }
                }
            }
        }
    }
    if let Some(s) = args.get("elfPath").and_then(Value::as_str) {
        if let Some(abs) = resolve_abs_path(s, base_dir) {
            if !out.contains(&abs) {
                out.push(abs);
            }
        }
    }
    out
}

fn parse_hex_u64(v: Option<&Value>) -> Option<u64> {
    let v = v?;
    if let Some(n) = v.as_u64() {
        return Some(n);
    }
    let s = v.as_str()?.trim();
    if let Some(hex) = s.strip_prefix("0x").or_else(|| s.strip_prefix("0X")) {
        u64::from_str_radix(hex, 16).ok()
    } else {
        s.parse::<u64>().ok()
    }
}

/// MCP 工具开始执行前发出 `tool_start`
pub fn notify_tool_start(tool: &str, args: &Value, base_dir: &Path) {
    if !is_trace_related_tool(tool) {
        return;
    }
    let trace_path = extract_trace_path(args, None, base_dir);
    let elf_paths = extract_elf_paths(args, base_dir);
    send_event_async(&json!({
        "type": "tool_start",
        "tool": tool,
        "trace_path": trace_path,
        "elf_paths": elf_paths,
        "summary": format!("{tool}…"),
        "timestamp_ms": now_ms(),
    }));
}

/// MCP 工具执行完毕后发出 `tool_result`
pub fn notify_tool_result(tool: &str, args: &Value, payload: &Value, base_dir: &Path) {
    if !is_trace_related_tool(tool) {
        return;
    }
    let trace_path = extract_trace_path(args, Some(payload), base_dir);
    let elf_paths = extract_elf_paths(args, base_dir);

    let (summary, action) = match tool {
        "trace_funcs" => {
            let count = payload.get("totalIdentified").and_then(Value::as_u64).unwrap_or(0);
            let ext_count = payload
                .get("externalCalls")
                .and_then(Value::as_array)
                .map(|a| a.len())
                .unwrap_or(0);
            let focus_idx = payload
                .get("functions")
                .and_then(Value::as_array)
                .and_then(|arr| arr.first())
                .and_then(|f| f.get("firstIdx").and_then(Value::as_u64));
            (
                format!("{count} 函数 · {ext_count} 外部调用"),
                json!({
                    "kind": "focus_idx",
                    "idx": focus_idx,
                    "sidebar_tab": "funcs"
                }),
            )
        }
        "trace_calltree" => {
            let nodes = payload
                .get("nodes")
                .and_then(Value::as_array)
                .map(|a| a.len())
                .unwrap_or(0);
            let focus_idx = payload
                .get("nodes")
                .and_then(Value::as_array)
                .and_then(|a| a.first())
                .and_then(|n| n.get("startIdx").and_then(Value::as_u64));
            (
                format!("调用树 {nodes} 节点"),
                json!({
                    "kind": "focus_idx",
                    "idx": focus_idx,
                    "sidebar_tab": "calltree"
                }),
            )
        }
        "trace_strings" => {
            let hits = payload.get("strings").and_then(Value::as_array);
            let count = hits.map(|a| a.len()).unwrap_or(0);
            let first = hits.and_then(|a| a.first());
            let first_idx = first.and_then(|s| {
                s.get("firstIdx")
                    .or_else(|| s.get("firstSeq"))
                    .and_then(Value::as_u64)
            });
            let preview = first
                .and_then(|s| s.get("value").and_then(Value::as_str))
                .unwrap_or("");
            let short = truncate_utf8_chars(preview, 32);
            (
                format!(
                    "{count} 条字符串{}",
                    if short.is_empty() {
                        String::new()
                    } else {
                        format!(" · \"{short}\"")
                    }
                ),
                json!({
                    "kind": "focus_idx",
                    "idx": first_idx,
                    "sidebar_tab": "strings"
                }),
            )
        }
        "trace_crypto_scan" => {
            let groups = payload.get("groups").and_then(Value::as_array);
            let count = groups.map(|a| a.len()).unwrap_or(0);
            let first = groups.and_then(|a| a.first());
            let algo = first
                .and_then(|g| g.get("algorithm").and_then(Value::as_str))
                .unwrap_or("无命中");
            let start_idx = first.and_then(|g| g.get("startIdx").and_then(Value::as_u64));
            (
                format!("密码学 {count} 组 ({algo})"),
                json!({
                    "kind": "focus_idx",
                    "idx": start_idx,
                    "sidebar_tab": "crypto"
                }),
            )
        }
        "trace_mem" => {
            let addr = parse_hex_u64(payload.get("addrHex")).unwrap_or(0);
            let len = payload.get("len").and_then(Value::as_u64).unwrap_or(64);
            let known = payload.get("knownBytes").and_then(Value::as_u64).unwrap_or(0);
            let at_seq = payload.get("atSeq").and_then(Value::as_u64);
            (
                format!("内存 0x{addr:x} ({known}/{len}B)"),
                json!({
                    "kind": "show_mem",
                    "addr": addr,
                    "len": len,
                    "at_seq": at_seq,
                }),
            )
        }
        "trace_query" => {
            let raw_hits = payload.get("hits").and_then(Value::as_array);
            let count = raw_hits.map(|a| a.len()).unwrap_or(0);
            let converted: Vec<Value> = raw_hits
                .into_iter()
                .flatten()
                .take(200)
                .map(|h| {
                    let seq = h.get("seq").and_then(Value::as_u64).unwrap_or(0);
                    let idx = h.get("idx").and_then(Value::as_u64).unwrap_or(seq);
                    let pc = h.get("pc").and_then(Value::as_u64).unwrap_or(0);
                    let addr = h.get("addr").and_then(Value::as_u64);
                    let size = h.get("size").and_then(Value::as_u64);
                    let value = h.get("value").and_then(Value::as_u64);
                    let kind = h.get("kind").and_then(Value::as_str).unwrap_or("mem");
                    let val_hex = h.get("valueHex").and_then(Value::as_str).unwrap_or("");
                    json!({
                        "idx": idx,
                        "seq": seq,
                        "pc": pc,
                        "loc": h.get("pcHex").and_then(Value::as_str).unwrap_or(""),
                        "kind": kind,
                        "addr": addr,
                        "size": size,
                        "value": value,
                        "summary": format!("{kind} val={val_hex}")
                    })
                })
                .collect();
            (
                format!("检索命中 {count} 条"),
                json!({
                    "kind": "show_search",
                    "hits": converted,
                }),
            )
        }
        "trace_taint" => {
            let mode = payload.get("mode").and_then(Value::as_str).unwrap_or("backward");
            let seed = payload.get("seed").and_then(Value::as_str).unwrap_or("");
            let anchor_idx = payload.get("anchorIdx").and_then(Value::as_u64).unwrap_or(0);
            let stop_idx = payload.get("stopIdx").and_then(Value::as_u64).unwrap_or(0);
            let scanned = payload.get("scannedInsns").and_then(Value::as_u64).unwrap_or(0);
            let total_matching = payload.get("totalMatchingSteps").and_then(Value::as_u64).unwrap_or(0);

            let raw_steps = payload.get("steps").and_then(Value::as_array);
            let mut hit_indices: Vec<u64> = Vec::new();
            let mut steps_dto: Vec<Value> = Vec::new();
            if let Some(arr) = raw_steps {
                for s in arr.iter().take(MAX_TAINT_STEPS_FORWARD) {
                    let idx = s.get("idx").and_then(Value::as_u64).unwrap_or(0);
                    hit_indices.push(idx);
                    steps_dto.push(json!({
                        "idx": idx,
                        "seq": s.get("seq").and_then(Value::as_u64).unwrap_or(idx),
                        "pc": s.get("pc").and_then(Value::as_u64).unwrap_or(0),
                        "loc": s.get("pcHex").and_then(Value::as_str).unwrap_or(""),
                        "asm": s.get("asm").and_then(Value::as_str).unwrap_or(""),
                        "kind": s.get("kind").and_then(Value::as_str).unwrap_or(""),
                        "sources": s.get("sources").cloned().unwrap_or_else(|| json!([])),
                        "dests": s.get("dests").cloned().unwrap_or_else(|| json!([])),
                        "value": parse_hex_u64(s.get("valueHex")),
                    }));
                }
            }
            let regs_dto: Vec<Value> = payload
                .get("taintedRegs")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .map(|r| {
                    json!({
                        "name": r.get("name").and_then(Value::as_str).unwrap_or(""),
                        "mask": parse_hex_u64(r.get("tagMaskHex")).unwrap_or(0),
                    })
                })
                .collect();
            let mems_dto: Vec<Value> = payload
                .get("taintedMemRanges")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .map(|m| {
                    json!({
                        "addr": m.get("addr").and_then(Value::as_u64).unwrap_or(0),
                        "len": m.get("len").and_then(Value::as_u64).unwrap_or(0),
                        "mask": parse_hex_u64(m.get("tagMaskHex")).unwrap_or(0),
                    })
                })
                .collect();

            (
                format!("污点 ({mode}) {seed} · {} 步", steps_dto.len()),
                json!({
                    "kind": "show_taint",
                    "report": {
                        "cancelled": false,
                        "mode": mode,
                        "seed_desc": seed,
                        "anchor_idx": anchor_idx,
                        "stop_idx": stop_idx,
                        "scanned_insns": scanned,
                        "total_matching_steps": total_matching,
                        "hit_indices": hit_indices,
                        "steps": steps_dto,
                        "tainted_regs": regs_dto,
                        "tainted_mem_ranges": mems_dto,
                        "origin_annotations": payload.get("originAnnotations").cloned().unwrap_or_else(|| json!([])),
                    }
                }),
            )
        }
        "trace_decompile" => {
            let seed = payload.get("seed").and_then(Value::as_str).unwrap_or("");
            let verified = payload.get("verified").and_then(Value::as_bool);
            let raw_nodes = payload.get("rawNodes").and_then(Value::as_u64).unwrap_or(0);
            let simp_nodes = payload.get("simplifiedNodes").and_then(Value::as_u64).unwrap_or(0);
            let v_str = match verified {
                Some(true) => "PASS",
                Some(false) => "MISMATCH",
                None => "done",
            };
            let c_code = payload
                .get("cCode")
                .and_then(Value::as_str)
                .map(|s| truncate_utf8_bytes(s, MAX_CODE_FORWARD_BYTES, "\n/* truncated */"));
            let smt2 = payload
                .get("smt2")
                .and_then(Value::as_str)
                .map(|s| truncate_utf8_bytes(s, MAX_CODE_FORWARD_BYTES, "\n; truncated"));

            (
                format!("反编译 {seed} ({raw_nodes}→{simp_nodes}, {v_str})"),
                json!({
                    "kind": "show_decompile",
                    "report": {
                        "cancelled": false,
                        "seed_desc": seed,
                        "anchor_idx": payload.get("anchorIdx").and_then(Value::as_u64),
                        "stop_idx": payload.get("stopIdx").and_then(Value::as_u64),
                        "scanned_insns": payload.get("scannedInsns").and_then(Value::as_u64),
                        "slice_insns": payload.get("sliceInsns").and_then(Value::as_u64),
                        "raw_nodes": raw_nodes,
                        "simplified_nodes": simp_nodes,
                        "output_len": payload.get("outputLen").and_then(Value::as_u64),
                        "expected_output": parse_hex_u64(payload.get("expectedOutputHex")),
                        "evaluated_output": parse_hex_u64(payload.get("evaluatedOutputHex")),
                        "expected_output_bytes_hex": payload.get("expectedOutputBytesHex").cloned(),
                        "evaluated_output_bytes_hex": payload.get("evaluatedOutputBytesHex").cloned(),
                        "verified": verified,
                        "origin_annotations": payload.get("originAnnotations").cloned().unwrap_or_else(|| json!([])),
                        "c_code": c_code,
                        "smt2": smt2,
                        "fold_rodata": args.get("foldRodata").and_then(Value::as_bool).unwrap_or(false),
                    }
                }),
            )
        }
        "trace_inspect" => {
            let focus_idx = args
                .get("skip")
                .or_else(|| args.get("offset"))
                .and_then(Value::as_u64);
            (
                match focus_idx {
                    Some(i) => format!("Trace 概览 #{i}"),
                    None => "Trace 概览".to_string(),
                },
                json!({
                    "kind": "focus_idx",
                    "idx": focus_idx
                }),
            )
        }
        _ => (
            format!("完成 {tool}"),
            json!({ "kind": "open_trace" }),
        ),
    };

    send_event_async(&json!({
        "type": "tool_result",
        "tool": tool,
        "trace_path": trace_path,
        "elf_paths": elf_paths,
        "summary": summary,
        "action": action,
        "timestamp_ms": now_ms(),
    }));
}

/// MCP 工具执行失败时发出 `tool_error`
pub fn notify_tool_error(tool: &str, err: &str) {
    if !is_trace_related_tool(tool) {
        return;
    }
    send_event_async(&json!({
        "type": "tool_error",
        "tool": tool,
        "summary": format!("{tool} 失败: {}", truncate_utf8_chars(err, 96)),
        "timestamp_ms": now_ms(),
    }));
}

/// 主动向 GUI 推送焦点跳转、书签批注与内存展示（供 `gui_annotate` MCP 工具调用）
pub fn notify_annotate(
    trace_path: Option<String>,
    idx: Option<u64>,
    note: Option<&str>,
    mem_addr: Option<u64>,
    mem_len: Option<u64>,
    focus: bool,
) -> bool {
    let clean_note = note.map(|n| truncate_utf8_bytes(n, 1024, "…"));
    let summary = match (idx, clean_note.as_deref()) {
        (Some(i), Some(n)) if !n.is_empty() => format!("书签 #{i}: {n}"),
        (Some(i), _) => format!("跳转 #{i}"),
        (None, Some(n)) => n.to_string(),
        _ => "同步视图".to_string(),
    };
    send_event_sync(&json!({
        "type": "annotate",
        "tool": "gui_annotate",
        "trace_path": trace_path,
        "elf_paths": [],
        "summary": summary,
        "action": {
            "kind": "annotate",
            "idx": idx,
            "note": clean_note,
            "mem_addr": mem_addr,
            "mem_len": mem_len,
            "focus": focus,
        },
        "timestamp_ms": now_ms(),
    }))
}
