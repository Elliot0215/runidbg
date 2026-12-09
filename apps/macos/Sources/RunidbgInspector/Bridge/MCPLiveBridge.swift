import AppKit
import Darwin
import Foundation
import Observation

// MARK: - Incoming MCP Live Event Models

struct MCPIncomingEvent: Decodable, Sendable {
    let type: String
    let tool: String?
    let tracePath: String?
    let elfPaths: [String]?
    let summary: String?
    let action: MCPIncomingAction?
    let timestampMs: UInt64?

    enum CodingKeys: String, CodingKey {
        case type, tool, summary, action
        case tracePath = "trace_path"
        case elfPaths = "elf_paths"
        case timestampMs = "timestamp_ms"
    }
}

struct MCPIncomingAction: Decodable, Sendable {
    let kind: String
    let idx: Int?
    let sidebarTab: String?
    let addr: UInt64?
    let len: Int?
    let atSeq: Int?
    let note: String?
    let memAddr: UInt64?
    let memLen: Int?
    let focus: Bool?
    let hits: [SearchHitItem]?
    let taintReport: TaintReportDTO?
    let decompileReport: DecompileReportDTO?

    enum CodingKeys: String, CodingKey {
        case kind, idx, addr, len, note, focus, hits, report
        case sidebarTab = "sidebar_tab"
        case atSeq = "at_seq"
        case memAddr = "mem_addr"
        case memLen = "mem_len"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .kind)
        self.kind = kind
        self.idx = try c.decodeIfPresent(Int.self, forKey: .idx)
        self.sidebarTab = try c.decodeIfPresent(String.self, forKey: .sidebarTab)
        self.addr = try c.decodeIfPresent(UInt64.self, forKey: .addr)
        self.len = try c.decodeIfPresent(Int.self, forKey: .len)
        self.atSeq = try c.decodeIfPresent(Int.self, forKey: .atSeq)
        self.note = try c.decodeIfPresent(String.self, forKey: .note)
        self.memAddr = try c.decodeIfPresent(UInt64.self, forKey: .memAddr)
        self.memLen = try c.decodeIfPresent(Int.self, forKey: .memLen)
        self.focus = try c.decodeIfPresent(Bool.self, forKey: .focus)
        self.hits = try c.decodeIfPresent([SearchHitItem].self, forKey: .hits)

        switch kind {
        case "show_taint":
            self.taintReport = try c.decodeIfPresent(TaintReportDTO.self, forKey: .report)
            self.decompileReport = nil
        case "show_decompile":
            self.taintReport = nil
            self.decompileReport = try c.decodeIfPresent(DecompileReportDTO.self, forKey: .report)
        default:
            self.taintReport = nil
            self.decompileReport = nil
        }
    }
}

struct MCPActivityEntry: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let type: String
    let tool: String
    let summary: String
    let tracePath: String?
    let focusIdx: Int?
}

// MARK: - MainActor Live State & Window Router

@MainActor
@Observable
final class MCPLiveCenter {
    static let shared = MCPLiveCenter()

    var isListening: Bool = false
    var socketPath: String = ""
    var followMCP: Bool = true
    var activeToolName: String? = nil
    var lastToolName: String? = nil
    var lastSummary: String? = nil
    var recentEvents: [MCPActivityEntry] = []

    /// 供菜单命令响应用（不在 getter 内修改 @Observable 属性）
    var hasActiveWindow: Bool = false
    /// 窗口焦点切换代数，保证多窗口切换时 SwiftUI 菜单栏 `⌘[` / `⌘]` 禁用态同步刷新
    var focusedWindowGeneration: Int = 0

    private final class WeakBox {
        weak var value: TraceDocumentModel?
        init(_ value: TraceDocumentModel) { self.value = value }
    }

    @ObservationIgnored private var openModels: [String: WeakBox] = [:]
    @ObservationIgnored private weak var focusedModel: TraceDocumentModel?
    @ObservationIgnored private var pendingEventsByPath: [String: [MCPIncomingEvent]] = [:]
    @ObservationIgnored private var pendingPathOrder: [String] = []
    @ObservationIgnored var openTraceWindowHandler: ((URL) -> Void)?

    var activeModel: TraceDocumentModel? {
        _ = focusedWindowGeneration
        if let f = focusedModel { return f }
        return openModels.values.compactMap(\.value).first
    }

    private init() {}

    static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    func register(model: TraceDocumentModel, makeFocused: Bool = true) {
        let key = Self.canonicalPath(model.url.path)
        openModels[key] = WeakBox(model)
        let prev = focusedModel
        if makeFocused || focusedModel == nil {
            focusedModel = model
        }
        pruneDeadModels()
        if focusedModel !== prev {
            focusedWindowGeneration &+= 1
        }
    }

    func markFocused(model: TraceDocumentModel) {
        let prev = focusedModel
        focusedModel = model
        let key = Self.canonicalPath(model.url.path)
        openModels[key] = WeakBox(model)
        pruneDeadModels()
        if focusedModel !== prev {
            focusedWindowGeneration &+= 1
        }
    }

    func clearFocus() {
        if focusedModel != nil {
            focusedModel = nil
            focusedWindowGeneration &+= 1
        }
        pruneDeadModels(preserveClearedFocus: true)
    }

    func unregister(model: TraceDocumentModel) {
        let key = Self.canonicalPath(model.url.path)
        if openModels[key]?.value === model || openModels[key]?.value == nil {
            openModels.removeValue(forKey: key)
        }
        pendingEventsByPath.removeValue(forKey: key)
        pendingPathOrder.removeAll { $0 == key }
        let prev = focusedModel
        if focusedModel === model {
            focusedModel = openModels.values.compactMap(\.value).first
        }
        pruneDeadModels()
        if focusedModel !== prev {
            focusedWindowGeneration &+= 1
        }
    }

    func clearPendingEvents(for path: String) {
        let key = Self.canonicalPath(path)
        pendingEventsByPath.removeValue(forKey: key)
        pendingPathOrder.removeAll { $0 == key }
    }

    @discardableResult
    func consumePendingEvent(for model: TraceDocumentModel) -> Bool {
        let key = Self.canonicalPath(model.url.path)
        pendingPathOrder.removeAll { $0 == key }
        guard let pending = pendingEventsByPath.removeValue(forKey: key), !pending.isEmpty else {
            return false
        }
        if followMCP {
            for ev in pending {
                model.applyLiveMCPEvent(ev)
            }
            return true
        }
        return false
    }

    private func pruneDeadModels(preserveClearedFocus: Bool = false) {
        openModels = openModels.filter { $0.value.value != nil }
        if !preserveClearedFocus && focusedModel == nil {
            focusedModel = openModels.values.compactMap(\.value).first
        }
        hasActiveWindow = (focusedModel != nil)
    }

    private func targetModel(for tracePath: String?) -> TraceDocumentModel? {
        pruneDeadModels()
        if let raw = tracePath, !raw.isEmpty {
            let key = Self.canonicalPath(raw)
            return openModels[key]?.value
        }
        return activeModel
    }

    private func enqueuePending(_ event: MCPIncomingEvent, for canon: String) {
        var list = pendingEventsByPath[canon, default: []]
        list.append(event)
        if list.count > 16 {
            list.removeFirst(list.count - 16)
        }
        pendingEventsByPath[canon] = list
        pendingPathOrder.removeAll { $0 == canon }
        pendingPathOrder.append(canon)
        if pendingPathOrder.count > 32 {
            let oldest = pendingPathOrder.removeFirst()
            pendingEventsByPath.removeValue(forKey: oldest)
        }
    }

    func handleIncomingEvent(_ event: MCPIncomingEvent) {
        let tool = event.tool ?? "mcp"
        let summary = event.summary ?? tool
        let now = Date()

        lastToolName = tool
        lastSummary = summary

        switch event.type {
        case "tool_start":
            activeToolName = tool
            if followMCP, let rawPath = event.tracePath, !rawPath.isEmpty {
                let canon = Self.canonicalPath(rawPath)
                if openModels[canon]?.value == nil, FileManager.default.fileExists(atPath: canon) {
                    openTraceWindowHandler?(URL(fileURLWithPath: canon))
                }
            }
            return

        case "tool_error":
            activeToolName = nil
            appendActivity(event: event, tool: tool, summary: summary, now: now)
            return

        default:
            activeToolName = nil
            appendActivity(event: event, tool: tool, summary: summary, now: now)
        }

        guard followMCP else { return }

        let shouldFocusWindow = event.action?.focus ?? true
        if let model = targetModel(for: event.tracePath) {
            let key = Self.canonicalPath(model.url.path)
            if !model.isInitialAnalysisReady || !(pendingEventsByPath[key]?.isEmpty ?? true) {
                enqueuePending(event, for: key)
            } else {
                model.applyLiveMCPEvent(event)
            }
            if shouldFocusWindow, let raw = event.tracePath {
                openTraceWindowHandler?(URL(fileURLWithPath: Self.canonicalPath(raw)))
            }
        } else if let rawPath = event.tracePath, !rawPath.isEmpty {
            let canon = Self.canonicalPath(rawPath)
            if FileManager.default.fileExists(atPath: canon) {
                enqueuePending(event, for: canon)
                openTraceWindowHandler?(URL(fileURLWithPath: canon))
            }
        }
    }

    private func appendActivity(event: MCPIncomingEvent, tool: String, summary: String, now: Date) {
        let focusIdx = event.action?.idx
            ?? event.action?.taintReport?.anchorIdx
            ?? event.action?.decompileReport?.anchorIdx
        recentEvents.insert(
            MCPActivityEntry(
                timestamp: now,
                type: event.type,
                tool: tool,
                summary: summary,
                tracePath: event.tracePath,
                focusIdx: focusIdx
            ),
            at: 0
        )
        if recentEvents.count > 25 {
            recentEvents = Array(recentEvents.prefix(25))
        }
    }

    func buildContextSnapshotJSON() -> Data {
        pruneDeadModels()
        let model = activeModel
        var dict: [String: Any] = [
            "connected": true,
            "follow_mcp": followMCP,
            "open_windows": openModels.keys.sorted(),
        ]
        if let m = model {
            dict["active_trace_path"] = m.url.path
            dict["selected_idx"] = m.selectedIdx
            dict["total_insns"] = m.totalInsns
            if let regs = m.regsSnapshot {
                dict["selected_pc"] = regs.pc
                dict["selected_pc_hex"] = formatHex(regs.pc)
                dict["selected_loc"] = regs.loc
            }
            if !m.memAddrText.isEmpty {
                dict["mem_addr"] = m.memAddrText
            }
            if let snap = m.memSnapshot, let range = m.selectedMemByteRange {
                let selAddr = snap.addr &+ UInt64(range.lowerBound)
                dict["mem_selection"] = [
                    "addr": selAddr,
                    "addr_hex": formatHex(selAddr),
                    "len": range.count,
                ]
            }
            if let elfs = m.info?.attachedElfs {
                dict["attached_elfs"] = elfs.map(\.path)
            }
            dict["bookmarks"] = m.bookmarks.map { bm in
                [
                    "idx": bm.idx,
                    "pc_hex": formatHex(bm.pc),
                    "loc": bm.loc,
                    "note": bm.note,
                ] as [String: Any]
            }
        }
        return (try? JSONSerialization.data(withJSONObject: dict)) ?? Data("{\"connected\":true}".utf8)
    }
}

// MARK: - Hardened POSIX Unix Domain Socket Listener (DispatchSource + SO_NOSIGPIPE + Lock-Protected Reply)

private final class LockedReplyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?

    func set(_ value: Data) {
        lock.lock()
        data = value
        lock.unlock()
    }

    func takeOrDefault(_ fallback: Data) -> Data {
        lock.lock()
        let v = data ?? fallback
        lock.unlock()
        return v
    }
}

final class MCPLiveSocketServer: @unchecked Sendable {
    static let shared = MCPLiveSocketServer()

    private let stateQueue = DispatchQueue(label: "dev.runidbg.inspector.mcp-state")
    private let clientQueue = DispatchQueue(
        label: "dev.runidbg.inspector.mcp-clients",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let clientSlots = DispatchSemaphore(value: 16)

    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var boundPath: String = ""
    private var boundInode: UInt64 = 0

    private init() {}

    static func resolveSocketPath() -> String {
        if let custom = ProcessInfo.processInfo.environment["RUNIDBG_GUI_SOCK"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".runidbg")
        try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        var dirSt = stat()
        if lstat(dir.path, &dirSt) == 0,
           (dirSt.st_mode & S_IFMT) == S_IFDIR,
           dirSt.st_uid == geteuid() {
            _ = chmod(dir.path, 0o700)
        }
        return dir.appendingPathComponent("inspector.sock").path
    }

    func start() {
        stateQueue.async { [weak self] in
            self?.startOnQueue()
        }
    }

    func stop() {
        stateQueue.sync {
            if let src = acceptSource {
                // 由 setCancelHandler 在 kqueue 完全卸载后关闭 listenFD，严守 libdispatch 契约
                src.cancel()
                acceptSource = nil
                listenFD = -1
            } else if listenFD >= 0 {
                close(listenFD)
                listenFD = -1
            }
            if !boundPath.isEmpty {
                var st = stat()
                if lstat(boundPath, &st) == 0,
                   (st.st_mode & S_IFMT) == S_IFSOCK,
                   UInt64(st.st_ino) == boundInode {
                    unlink(boundPath)
                }
                boundPath = ""
                boundInode = 0
            }
        }
        DispatchQueue.main.async {
            MCPLiveCenter.shared.isListening = false
        }
    }

    private func startOnQueue() {
        guard listenFD < 0 else { return }
        signal(SIGPIPE, SIG_IGN)

        let path = Self.resolveSocketPath()
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < 103 else { return }

        // 校验父目录属主与权限，拒绝在符号链接或组/他写目录中绑定 socket（不使用进程级 umask）
        let parentPath = URL(fileURLWithPath: path).deletingLastPathComponent().path
        var parentStat = stat()
        guard lstat(parentPath, &parentStat) == 0,
              (parentStat.st_mode & S_IFMT) == S_IFDIR,
              parentStat.st_uid == geteuid(),
              (parentStat.st_mode & 0o022) == 0 else {
            return
        }

        // 仅清理已失效的 S_IFSOCK，绝不删除符号链接或普通文件
        var existingStat = stat()
        if lstat(path, &existingStat) == 0 {
            let modeType = existingStat.st_mode & S_IFMT
            guard modeType == S_IFSOCK else { return }
            if isSocketAlive(path: path) {
                return
            }
            unlink(path)
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dst in
                for (i, b) in pathBytes.enumerated() {
                    dst[i] = CChar(bitPattern: b)
                }
                dst[pathBytes.count] = 0
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, addrLen)
            }
        }

        guard bindRes == 0 else {
            close(fd)
            return
        }
        guard chmod(path, 0o600) == 0 else {
            close(fd)
            unlink(path)
            return
        }

        guard listen(fd, 16) == 0 else {
            close(fd)
            unlink(path)
            return
        }

        var boundStat = stat()
        let inode: UInt64 = (lstat(path, &boundStat) == 0) ? UInt64(boundStat.st_ino) : 0

        self.listenFD = fd
        self.boundPath = path
        self.boundInode = inode

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: stateQueue)
        src.setEventHandler { [weak self] in
            self?.drainAccepts(listenFD: fd)
        }
        src.setCancelHandler {
            close(fd)
        }
        src.resume()
        self.acceptSource = src

        DispatchQueue.main.async {
            MCPLiveCenter.shared.socketPath = path
            MCPLiveCenter.shared.isListening = true
        }
    }

    private func isSocketAlive(path: String) -> Bool {
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { return false }
        defer { close(probe) }

        let pFlags = fcntl(probe, F_GETFL, 0)
        if pFlags >= 0 {
            _ = fcntl(probe, F_SETFL, pFlags | O_NONBLOCK)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < 103 else { return false }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dst in
                for (i, b) in bytes.enumerated() { dst[i] = CChar(bitPattern: b) }
                dst[bytes.count] = 0
            }
        }
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(probe, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if rc == 0 { return true }
        guard errno == EINPROGRESS || errno == EWOULDBLOCK else { return false }

        var pfd = pollfd(fd: probe, events: Int16(POLLOUT), revents: 0)
        let pr = poll(&pfd, 1, 200)
        guard pr > 0 else { return false }
        var soErr: Int32 = 0
        var soLen = socklen_t(MemoryLayout<Int32>.size)
        if getsockopt(probe, SOL_SOCKET, SO_ERROR, &soErr, &soLen) == 0 {
            return soErr == 0
        }
        return false
    }

    private func drainAccepts(listenFD: Int32) {
        while true {
            let clientFD = accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break // EAGAIN / EWOULDBLOCK
            }
            if clientSlots.wait(timeout: .now()) != .success {
                close(clientFD)
                continue
            }
            clientQueue.async { [weak self] in
                defer { self?.clientSlots.signal() }
                self?.handleClient(fd: clientFD)
            }
        }
    }

    private func handleClient(fd: Int32) {
        defer { close(fd) }
        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        guard getpeereid(fd, &peerUID, &peerGID) == 0, peerUID == geteuid() else {
            return
        }
        // Darwin 上 accept() 会继承 listenFD 的 O_NONBLOCK，必须立即清除以恢复阻塞 I/O 与 SO_RCVTIMEO/SO_SNDTIMEO
        let cFlags = fcntl(fd, F_GETFL, 0)
        if cFlags >= 0 && (cFlags & O_NONBLOCK) != 0 {
            _ = fcntl(fd, F_SETFL, cFlags & ~O_NONBLOCK)
        }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        let connDeadline = Date().addingTimeInterval(5.0)
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16384)
        let maxBytes = 6 * 1024 * 1024

        while true {
            let rem = connDeadline.timeIntervalSinceNow
            if rem <= 0 { break }
            let sec = Int(rem)
            let usec = Int32(min(999_999, max(1000, Int((rem - Double(sec)) * 1_000_000))))
            var tv = timeval(tv_sec: sec, tv_usec: usec)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            let n = read(fd, &chunk, chunk.count)
            if n > 0 {
                if buffer.count + n > maxBytes {
                    return
                }
                buffer.append(contentsOf: chunk[0..<n])
                while let nlIdx = buffer.firstIndex(of: 0x0A) {
                    let lineData = Data(buffer[..<nlIdx])
                    buffer.removeSubrange(...nlIdx)
                    if !lineData.isEmpty {
                        if processLine(lineData, replyFD: fd, deadline: connDeadline) {
                            return
                        }
                    }
                }
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }

        if !buffer.isEmpty && buffer.count < maxBytes && connDeadline.timeIntervalSinceNow > 0 {
            _ = processLine(buffer, replyFD: fd, deadline: connDeadline)
        }
    }

    private func writeAll(fd: Int32, data: Data, deadline: Date) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            var written = 0
            while written < raw.count {
                let rem = deadline.timeIntervalSinceNow
                if rem <= 0 { break }
                let sec = Int(rem)
                let usec = Int32(min(999_999, max(1000, Int((rem - Double(sec)) * 1_000_000))))
                var tv = timeval(tv_sec: sec, tv_usec: usec)
                setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

                let n = write(fd, base.advanced(by: written), raw.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }

    private func processLine(_ lineData: Data, replyFD: Int32, deadline: Date) -> Bool {
        guard let event = try? JSONDecoder().decode(MCPIncomingEvent.self, from: lineData) else {
            return false
        }
        if event.type == "get_context" {
            let sem = DispatchSemaphore(value: 0)
            let box = LockedReplyBox()
            DispatchQueue.main.async {
                box.set(MCPLiveCenter.shared.buildContextSnapshotJSON())
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + .milliseconds(400))
            var out = box.takeOrDefault(Data("{\"connected\":true,\"timed_out\":true}".utf8))
            out.append(0x0A)
            writeAll(fd: replyFD, data: out, deadline: deadline)
            return true
        }
        DispatchQueue.main.async {
            MCPLiveCenter.shared.handleIncomingEvent(event)
        }
        return false
    }
}
