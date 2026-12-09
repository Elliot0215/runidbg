import CRunidbgFFI
import Foundation

enum RunidbgError: LocalizedError {
    case openFailed(String)
    case ffiError(String)
    case decodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let s), .ffiError(let s), .decodeFailed(let s):
            return s
        }
    }
}

/// 协作式取消令牌（封装 Rust `RunidbgCancelToken *`）
final class CancelHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var ptr: OpaquePointer?

    init() {
        self.ptr = runidbg_cancel_token_new()
    }

    deinit {
        lock.lock()
        let p = ptr
        ptr = nil
        lock.unlock()
        if let p {
            runidbg_cancel_token_free(p)
        }
    }

    func cancel() {
        withExtendedLifetime(self) {
            lock.lock()
            let p = ptr
            lock.unlock()
            if let p {
                runidbg_cancel_token_cancel(p)
            }
        }
    }

    func withPointer<R>(_ body: (OpaquePointer?) -> R) -> R {
        withExtendedLifetime(self) {
            lock.lock()
            let p = ptr
            lock.unlock()
            return body(p)
        }
    }
}

/// 线程安全的 Rust `RunidbgSession` 句柄封装（底层 `Arc<TraceReader>` 支持并发只读查询）
final class TraceSessionHandle: @unchecked Sendable {
    private let ptr: OpaquePointer
    let path: String
    let totalInsns: Int

    init(path: String, fallbackBase: UInt64 = 0) throws {
        var errPtr: UnsafeMutablePointer<CChar>? = nil
        let raw = path.withCString { cPath in
            runidbg_session_open(cPath, fallbackBase, &errPtr)
        }
        guard let session = raw else {
            let msg: String
            if let e = errPtr {
                msg = String(cString: e)
                runidbg_string_free(e)
            } else {
                msg = "打开 Trace 失败"
            }
            throw RunidbgError.openFailed(msg)
        }
        if let e = errPtr {
            runidbg_string_free(e)
        }
        self.ptr = session
        self.path = path
        self.totalInsns = Int(runidbg_session_total_insns(session))
    }

    deinit {
        runidbg_session_close(ptr)
    }

    // MARK: - ELF Attachment

    func attachElf(path elfPath: String, baseOverride: UInt64 = 0) throws {
        try withExtendedLifetime(self) {
            var errPtr: UnsafeMutablePointer<CChar>? = nil
            let rc = elfPath.withCString { cPath in
                runidbg_session_attach_elf(ptr, cPath, baseOverride, &errPtr)
            }
            if rc != 0 {
                let msg = errPtr.map { String(cString: $0) } ?? "挂载 ELF 失败"
                if let e = errPtr { runidbg_string_free(e) }
                throw RunidbgError.ffiError(msg)
            }
            if let e = errPtr { runidbg_string_free(e) }
        }
    }

    func clearElfs() {
        withExtendedLifetime(self) {
            _ = runidbg_session_clear_elfs(ptr)
        }
    }

    // MARK: - Hot-path Virtualized Disassembly Fetch

    func fetchRows(startIdx: Int, count: Int) -> [DisasmRow] {
        guard count > 0, startIdx >= 0, startIdx < totalInsns else { return [] }
        return withExtendedLifetime(self) {
            guard let batchPtr = runidbg_fetch_rows(ptr, UInt64(startIdx), count) else {
                return []
            }
            defer { runidbg_rows_free(batchPtr) }

            let n = batchPtr.pointee.len
            guard n > 0, let rowsBase = batchPtr.pointee.rows else { return [] }

            var result: [DisasmRow] = []
            result.reserveCapacity(n)
            for i in 0..<n {
                let r = rowsBase.advanced(by: i).pointee
                result.append(
                    DisasmRow(
                        idx: r.idx,
                        seq: r.seq,
                        opcode: r.opcode,
                        pc: r.pc,
                        flags: r.flags,
                        memAddr: r.mem_addr,
                        memSize: r.mem_size,
                        moduleLoc: r.module_loc.map { String(cString: $0) } ?? "",
                        mnemonic: r.mnemonic.map { String(cString: $0) } ?? "",
                        operands: r.operands.map { String(cString: $0) } ?? "",
                        annotation: r.annotation.map { String(cString: $0) } ?? ""
                    )
                )
            }
            return result
        }
    }

    private static let ffiQueue = DispatchQueue(
        label: "dev.runidbg.inspector.ffi",
        qos: .userInitiated,
        attributes: .concurrent
    )

    static func openAsync(path: String, fallbackBase: UInt64 = 0) async throws -> TraceSessionHandle {
        try await runOnFFIQueue(cancel: nil) {
            try TraceSessionHandle(path: path, fallbackBase: fallbackBase)
        }
    }

    /// 在独立 GCD 队列执行阻塞式 Rust FFI，避免耗尽 Swift 协作线程池，并自动联动取消令牌
    static func runOnFFIQueue<T: Sendable>(
        cancel: CancelHandle? = nil,
        _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                ffiQueue.async {
                    if Task.isCancelled {
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        cont.resume(returning: try work())
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancel?.cancel()
        }
    }

    // MARK: - JSON Analysis Helpers

    private func decodeJSON<T: Decodable>(_ rawPtr: UnsafeMutablePointer<CChar>?, as type: T.Type) throws -> T {
        guard let p = rawPtr else {
            throw RunidbgError.ffiError("FFI 返回空指针")
        }
        defer { runidbg_string_free(p) }
        let str = String(cString: p)
        guard let data = str.data(using: .utf8) else {
            throw RunidbgError.decodeFailed("非有效 UTF-8 响应")
        }
        let decoder = JSONDecoder()
        // 必须先检查 {"error": "..."}，避免全可选字段 DTO（如 TaintReportDTO/DecompileReportDTO）吞掉错误
        if let errEnv = try? decoder.decode(FfiErrorEnvelope.self, from: data), let err = errEnv.error {
            throw RunidbgError.ffiError(err)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw RunidbgError.decodeFailed("解析 \(T.self) 失败: \(error.localizedDescription)")
        }
    }

    func attachElfAsync(path elfPath: String, baseOverride: UInt64 = 0) async throws {
        try await Self.runOnFFIQueue {
            try self.attachElf(path: elfPath, baseOverride: baseOverride)
        }
    }

    func clearElfsAsync() async {
        _ = try? await Self.runOnFFIQueue {
            self.clearElfs()
        }
    }

    func loadInfo() async throws -> SessionInfo {
        try await Self.runOnFFIQueue {
            try withExtendedLifetime(self) {
                try self.decodeJSON(runidbg_session_info_json(self.ptr), as: SessionInfo.self)
            }
        }
    }

    func analyzeFuncs(topN: Int = 250) async throws -> FuncsReport {
        try await Self.runOnFFIQueue {
            try withExtendedLifetime(self) {
                try self.decodeJSON(runidbg_analyze_funcs_json(self.ptr, topN), as: FuncsReport.self)
            }
        }
    }

    func analyzeCalltree(maxDepth: Int = 16, minInsns: Int = 1) async throws -> CallTreeReport {
        try await Self.runOnFFIQueue {
            try withExtendedLifetime(self) {
                try self.decodeJSON(
                    runidbg_analyze_calltree_json(self.ptr, maxDepth, minInsns),
                    as: CallTreeReport.self
                )
            }
        }
    }

    func scanStrings(
        minLen: Int = 4,
        onlyWrites: Bool = true,
        finalOnly: Bool = true,
        dedupAddr: Bool = true,
        filter: String = "",
        limit: Int = 500
    ) async throws -> StringsReport {
        try await Self.runOnFFIQueue {
            try withExtendedLifetime(self) {
                let raw: UnsafeMutablePointer<CChar>? = filter.withCString { cFilter in
                    runidbg_scan_strings_json(
                        self.ptr,
                        minLen,
                        onlyWrites,
                        finalOnly,
                        dedupAddr,
                        cFilter,
                        limit
                    )
                }
                return try self.decodeJSON(raw, as: StringsReport.self)
            }
        }
    }

    func scanCrypto() async throws -> CryptoReport {
        try await Self.runOnFFIQueue {
            try withExtendedLifetime(self) {
                try self.decodeJSON(runidbg_scan_crypto_json(self.ptr), as: CryptoReport.self)
            }
        }
    }

    func regsAt(idx: Int) async throws -> RegsSnapshot {
        try await Self.runOnFFIQueue {
            try withExtendedLifetime(self) {
                try self.decodeJSON(runidbg_regs_at_json(self.ptr, UInt64(max(0, idx))), as: RegsSnapshot.self)
            }
        }
    }

    func memAt(addr: UInt64, len: Int, idx: Int) async throws -> MemSnapshot {
        try await Self.runOnFFIQueue {
            try withExtendedLifetime(self) {
                try self.decodeJSON(
                    runidbg_mem_at_json(self.ptr, addr, len, UInt64(max(0, idx))),
                    as: MemSnapshot.self
                )
            }
        }
    }

    func search(queryDict: [String: Any], cancel: CancelHandle?) async throws -> SearchReport {
        let jsonData = try JSONSerialization.data(withJSONObject: queryDict)
        let jsonStr = String(data: jsonData, encoding: .utf8) ?? "{}"
        return try await Self.runOnFFIQueue(cancel: cancel) {
            try withExtendedLifetime(self) {
                let raw: UnsafeMutablePointer<CChar>? = jsonStr.withCString { cQ in
                    if let cancel {
                        return cancel.withPointer { tok in
                            runidbg_search_json(self.ptr, cQ, tok)
                        }
                    } else {
                        return runidbg_search_json(self.ptr, cQ, nil)
                    }
                }
                return try self.decodeJSON(raw, as: SearchReport.self)
            }
        }
    }

    func runTaint(reqDict: [String: Any], cancel: CancelHandle?) async throws -> TaintReportDTO {
        let jsonData = try JSONSerialization.data(withJSONObject: reqDict)
        let jsonStr = String(data: jsonData, encoding: .utf8) ?? "{}"
        return try await Self.runOnFFIQueue(cancel: cancel) {
            try withExtendedLifetime(self) {
                let raw: UnsafeMutablePointer<CChar>? = jsonStr.withCString { cReq in
                    if let cancel {
                        return cancel.withPointer { tok in
                            runidbg_run_taint_json(self.ptr, cReq, tok)
                        }
                    } else {
                        return runidbg_run_taint_json(self.ptr, cReq, nil)
                    }
                }
                return try self.decodeJSON(raw, as: TaintReportDTO.self)
            }
        }
    }

    func runDecompile(reqDict: [String: Any], cancel: CancelHandle?) async throws -> DecompileReportDTO {
        let jsonData = try JSONSerialization.data(withJSONObject: reqDict)
        let jsonStr = String(data: jsonData, encoding: .utf8) ?? "{}"
        return try await Self.runOnFFIQueue(cancel: cancel) {
            try withExtendedLifetime(self) {
                let raw: UnsafeMutablePointer<CChar>? = jsonStr.withCString { cReq in
                    if let cancel {
                        return cancel.withPointer { tok in
                            runidbg_run_decompile_json(self.ptr, cReq, tok)
                        }
                    } else {
                        return runidbg_run_decompile_json(self.ptr, cReq, nil)
                    }
                }
                return try self.decodeJSON(raw, as: DecompileReportDTO.self)
            }
        }
    }
}
