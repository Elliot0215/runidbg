import AppKit
import Foundation
import Observation

enum SidebarTab: String, CaseIterable, Identifiable {
    case funcs = "函数"
    case calltree = "调用树"
    case strings = "字符串"
    case crypto = "密码学"
    case bookmarks = "书签"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .funcs: return "function"
        case .calltree: return "list.bullet.indent"
        case .strings: return "textformat.abc"
        case .crypto: return "lock.shield"
        case .bookmarks: return "bookmark"
        }
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case state = "状态"
    case decompile = "反编译"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .state: return "cpu"
        case .decompile: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

enum BottomDockTab: String, CaseIterable, Identifiable {
    case timeline = "时间轴"
    case taint = "污点链"
    case search = "搜索"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .timeline: return "chart.bar.xaxis"
        case .taint: return "point.3.connected.trianglepath.dotted"
        case .search: return "magnifyingglass"
        }
    }
}

struct MCPFloatingToast: Identifiable, Equatable {
    let id = UUID()
    let tool: String
    let detail: String
    let accentKind: String // "blue" | "magenta" | "green" | "amber"
}

/// 单窗口 Trace 文档状态机（`@MainActor @Observable`）
@MainActor
@Observable
final class TraceDocumentModel {
    let url: URL
    private(set) var session: TraceSessionHandle?
    private(set) var isInitialAnalysisReady = false
    var loadError: String?
    var isLoading = true

    // Core reports
    var info: SessionInfo?
    var funcsReport: FuncsReport?
    var callTreeReport: CallTreeReport?
    var stringsReport: StringsReport?
    var cryptoReport: CryptoReport?

    // JNI quick lookup
    var jniTagByIdx: [Int: String] = [:]
    var jniTagByCallerPc: [UInt64: String] = [:]

    // Active navigation & selection
    var selectedIdx: Int = 0
    var scrollRequestToken: Int = 0
    private var backStack: [Int] = []
    private var forwardStack: [Int] = []

    // UI Panels (Xcode / Final Cut Pro layout)
    var sidebarTab: SidebarTab = .funcs
    var inspectorTab: InspectorTab = .state
    var bottomDockTab: BottomDockTab = .timeline
    var showLeftSidebar: Bool = true
    var showRightInspector: Bool = true
    var showBottomDock: Bool = true
    var timelineMiniMode: Bool = false
    var showCommandPalette: Bool = false

    // Shared timeline zoom/hover state (displayed in unified bottom dock header)
    var timelineZoom: Double = 1.0
    var timelinePanOffset: Double = 0.0
    var timelineHoveredNode: CallTreeNodeItem?
    var timelineHoveredIdx: Int?

    // Filters
    var sidebarFilter: String = ""
    var stringsOnlyWrites: Bool = true
    var stringsFinalOnly: Bool = true

    // Live Inspector state
    var regsSnapshot: RegsSnapshot?
    var memAddrText: String = ""
    var memLen: Int = 128
    var memSnapshot: MemSnapshot?
    var selectedMemByteRange: ClosedRange<Int>?

    // Taint & Decompile
    var isRunningTaint = false
    var taintReport: TaintReportDTO?
    var taintedIndices: Set<UInt64> = []
    @ObservationIgnored private var taintCancel: CancelHandle?
    @ObservationIgnored private var taintTask: Task<Void, Never>?

    var isRunningDecompile = false
    var decompileFoldRodata: Bool = true
    var decompileFromStart: Bool = false
    var decompileReport: DecompileReportDTO?
    var lastDecompileSeed: (seedType: String, addr: UInt64?, len: Int, reg: String?, anchorIdx: Int)?
    @ObservationIgnored private var decompileCancel: CancelHandle?
    @ObservationIgnored private var decompileTask: Task<Void, Never>?

    // Search
    var searchKind: String = "ascii"
    var searchQuery: String = ""
    var isSearching = false
    var searchReport: SearchReport?
    @ObservationIgnored private var searchCancel: CancelHandle?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    // Bookmarks & Quiet Status Message
    var bookmarks: [TraceBookmark] = []
    var bookmarkedIndices: Set<Int> = []
    var statusMessage: String?
    @ObservationIgnored private var statusClearTask: Task<Void, Never>?

    // Bold "Developer Joy" Motion & MCP Ghost Pilot Choreography
    var mcpToast: MCPFloatingToast?
    @ObservationIgnored private var mcpToastClearTask: Task<Void, Never>?
    var mcpArrivalRowIdx: Int?
    var mcpArrivalToken: Int = 0
    var taintRevealToken: Int = 0
    var searchFocusToken: Int = 0

    // 分离数据变更（清 LRU 缓存）与覆盖层变更（仅重绘可见行，不清空 64 页缓存）
    var tableDataVersion: Int = 0
    var tableOverlayVersion: Int = 0
    var tableRefreshToken: Int { tableDataVersion + tableOverlayVersion }

    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var regsTask: Task<Void, Never>?
    @ObservationIgnored private var memTask: Task<Void, Never>?
    @ObservationIgnored private var stringsTask: Task<Void, Never>?
    @ObservationIgnored private var elfTask: Task<Void, Never>?

    init(url: URL) {
        self.url = url
        self.openTask = Task { [weak self] in
            await self?.openAndAnalyze()
        }
    }

    func retryOpen() {
        openTask?.cancel()
        openTask = Task { [weak self] in
            await self?.openAndAnalyze()
        }
    }

    func close() {
        openTask?.cancel()
        regsTask?.cancel()
        memTask?.cancel()
        stringsTask?.cancel()
        elfTask?.cancel()
        taintTask?.cancel()
        decompileTask?.cancel()
        searchTask?.cancel()
        statusClearTask?.cancel()
        mcpToastClearTask?.cancel()
        taintCancel?.cancel()
        decompileCancel?.cancel()
        searchCancel?.cancel()
        session = nil
    }

    var fileName: String { url.lastPathComponent }
    var totalInsns: Int { session?.totalInsns ?? 0 }
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var hasAttachedElf: Bool { !(info?.attachedElfs.isEmpty ?? true) }

    func showStatus(_ message: String) {
        statusMessage = message
        statusClearTask?.cancel()
        statusClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled {
                self?.statusMessage = nil
            }
        }
    }

    func presentMCPToast(tool: String, detail: String, accentKind: String = "blue") {
        mcpToast = MCPFloatingToast(tool: tool, detail: detail, accentKind: accentKind)
        mcpToastClearTask?.cancel()
        mcpToastClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled {
                self?.mcpToast = nil
            }
        }
    }

    func triggerMCPArrivalSweep(at idx: Int) {
        mcpArrivalRowIdx = idx
        mcpArrivalToken &+= 1
    }

    func openAndAnalyze() async {
        isLoading = true
        isInitialAnalysisReady = false
        loadError = nil
        do {
            let path = url.path
            let handle = try await TraceSessionHandle.openAsync(path: path)
            guard !Task.isCancelled else { return }
            self.session = handle
            self.isLoading = false
            self.tableDataVersion &+= 1

            RecentTracesStore.shared.add(url: url)

            async let infoReq = handle.loadInfo()
            async let funcsReq = handle.analyzeFuncs(topN: 300)
            async let treeReq = handle.analyzeCalltree(maxDepth: 16, minInsns: 1)
            async let strReq = handle.scanStrings(
                minLen: 4,
                onlyWrites: stringsOnlyWrites,
                finalOnly: stringsFinalOnly,
                dedupAddr: true,
                filter: "",
                limit: 500
            )
            async let cryptoReq = handle.scanCrypto()

            let loadedInfo = try? await infoReq
            let loadedFuncs = try? await funcsReq
            let loadedTree = try? await treeReq
            let loadedStrs = try? await strReq
            let loadedCrypto = try? await cryptoReq
            guard !Task.isCancelled else { return }

            self.info = loadedInfo
            if let f = loadedFuncs {
                self.funcsReport = f
                rebuildJniLookup(from: f)
                self.tableOverlayVersion &+= 1
            }
            self.callTreeReport = loadedTree
            self.stringsReport = loadedStrs
            self.cryptoReport = loadedCrypto

            self.isInitialAnalysisReady = true
            // Do not steal focus if user switched windows while loading
            MCPLiveCenter.shared.register(model: self, makeFocused: false)
            let hadPending = MCPLiveCenter.shared.consumePendingEvent(for: self)
            if !hadPending {
                selectRow(0, pushHistory: false, requestScroll: true)
            }
        } catch {
            guard !Task.isCancelled else { return }
            self.loadError = error.localizedDescription
            self.isLoading = false
            MCPLiveCenter.shared.clearPendingEvents(for: url.path)
        }
    }

    private func rebuildJniLookup(from report: FuncsReport) {
        var byIdx: [Int: String] = [:]
        var byPc: [UInt64: String] = [:]
        for ext in report.externalCalls where ext.kind == "jni" {
            byIdx[ext.firstIdx] = ext.name
            for c in ext.callers {
                byPc[c.pc] = ext.name
            }
        }
        self.jniTagByIdx = byIdx
        self.jniTagByCallerPc = byPc
    }

    // MARK: - Navigation

    func selectRow(_ idx: Int, pushHistory: Bool = true, requestScroll: Bool = false) {
        guard totalInsns > 0 else { return }
        let clamped = max(0, min(idx, totalInsns - 1))
        if pushHistory && clamped != selectedIdx {
            backStack.append(selectedIdx)
            if backStack.count > 200 { backStack.removeFirst() }
            forwardStack.removeAll()
        }
        selectedIdx = clamped
        if pushHistory {
            MCPLiveCenter.shared.markFocused(model: self)
        }
        if requestScroll {
            scrollRequestToken += 1
        }
        refreshRegsAndMemForSelection()
    }

    func goBack() {
        guard let prev = backStack.popLast() else { return }
        forwardStack.append(selectedIdx)
        selectRow(prev, pushHistory: false, requestScroll: true)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(selectedIdx)
        selectRow(next, pushHistory: false, requestScroll: true)
    }

    func jumpToAddressInMem(_ addr: UInt64, len: Int? = nil) {
        guard addr != 0 else { return }
        memAddrText = formatHex(addr)
        selectedMemByteRange = nil
        if let len {
            let validSizes = [64, 128, 256, 512]
            memLen = validSizes.first(where: { $0 >= len }) ?? 512
        }
        inspectorTab = .state
        showRightInspector = true
        refreshMemSnapshot()
    }

    func setTimelineZoom(_ newZoom: Double) {
        let clamped = max(1.0, min(256.0, newZoom))
        let total = max(1, totalInsns)
        let focus = Double(selectedIdx) / Double(total)
        let newSpan = 1.0 / clamped
        timelineZoom = clamped
        timelinePanOffset = max(0.0, min(1.0 - newSpan, focus - newSpan / 2.0))
    }

    func resetTimelineZoom() {
        timelineZoom = 1.0
        timelinePanOffset = 0.0
    }

    private func refreshRegsAndMemForSelection() {
        guard let session else { return }
        let idx = selectedIdx
        regsTask?.cancel()
        regsTask = Task { [weak self] in
            if let snap = try? await session.regsAt(idx: idx), !Task.isCancelled {
                self?.regsSnapshot = snap
            }
        }
        if !memAddrText.isEmpty {
            refreshMemSnapshot()
        }
    }

    func zoomToTimelineRange(startIdx: Int, endIdx: Int) {
        let total = max(1, totalInsns)
        let spanInsns = max(16, endIdx - startIdx + 1)
        let desiredSpan = min(1.0, max(1.0 / 256.0, Double(spanInsns) * 1.15 / Double(total)))
        let newZoom = max(1.0, min(256.0, 1.0 / desiredSpan))
        let center = Double(startIdx + endIdx) * 0.5 / Double(total)
        let actualSpan = 1.0 / newZoom
        timelineZoom = newZoom
        timelinePanOffset = max(0.0, min(1.0 - actualSpan, center - actualSpan * 0.5))
    }

    func refreshMemSnapshot() {
        memTask?.cancel()
        guard let session else { return }
        guard let addr = parseHexOrDec(memAddrText), addr != 0 else { return }
        let idx = selectedIdx
        let length = memLen
        memTask = Task { [weak self] in
            if let snap = try? await session.memAt(addr: addr, len: length, idx: idx), !Task.isCancelled {
                self?.memSnapshot = snap
            }
        }
    }

    // MARK: - Strings Reload

    func reloadStrings() {
        guard let session else { return }
        let onlyW = stringsOnlyWrites
        let finalO = stringsFinalOnly
        stringsTask?.cancel()
        stringsTask = Task { [weak self] in
            if let rep = try? await session.scanStrings(
                minLen: 4,
                onlyWrites: onlyW,
                finalOnly: finalO,
                dedupAddr: true,
                filter: "",
                limit: 500
            ), !Task.isCancelled {
                self?.stringsReport = rep
            }
        }
    }

    // MARK: - ELF Attachment

    func attachElf(url elfUrl: URL, baseOverride: UInt64 = 0) {
        attachElfs([(elfUrl, baseOverride)])
    }

    func attachElfs(_ items: [(URL, UInt64)]) {
        guard let session, !items.isEmpty else { return }
        elfTask?.cancel()
        elfTask = Task { [weak self] in
            var attachedNames: [String] = []
            do {
                for (elfUrl, baseOverride) in items {
                    guard !Task.isCancelled else { return }
                    try await session.attachElfAsync(path: elfUrl.path, baseOverride: baseOverride)
                    attachedNames.append(elfUrl.lastPathComponent)
                }
                guard !Task.isCancelled else { return }
                let loadedInfo = try? await session.loadInfo()
                guard !Task.isCancelled else { return }
                let loadedFuncs = try? await session.analyzeFuncs(topN: 300)
                guard !Task.isCancelled else { return }
                let loadedTree = try? await session.analyzeCalltree(maxDepth: 16, minInsns: 1)
                guard !Task.isCancelled, let self else { return }

                self.info = loadedInfo
                if let f = loadedFuncs {
                    self.funcsReport = f
                    self.rebuildJniLookup(from: f)
                }
                self.callTreeReport = loadedTree
                self.tableDataVersion &+= 1
                self.refreshRegsAndMemForSelection()
                let label = attachedNames.count == 1 ? attachedNames[0] : "\(attachedNames.count) 个 ELF"
                self.showStatus("已挂载 \(label)")
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.showStatus("挂载 ELF 失败: \(error.localizedDescription)")
            }
        }
    }

    func clearElfs() {
        guard let session else { return }
        elfTask?.cancel()
        elfTask = Task { [weak self] in
            await session.clearElfsAsync()
            guard !Task.isCancelled else { return }
            let loadedInfo = try? await session.loadInfo()
            guard !Task.isCancelled else { return }
            let loadedFuncs = try? await session.analyzeFuncs(topN: 300)
            guard !Task.isCancelled else { return }
            let loadedTree = try? await session.analyzeCalltree(maxDepth: 16, minInsns: 1)
            guard !Task.isCancelled, let self else { return }

            self.info = loadedInfo
            if let f = loadedFuncs {
                self.funcsReport = f
                self.rebuildJniLookup(from: f)
            }
            self.callTreeReport = loadedTree
            self.tableDataVersion &+= 1
            self.refreshRegsAndMemForSelection()
            self.showStatus("已卸载 ELF")
        }
    }

    // MARK: - Taint

    func runTaint(mode: String, memAddr: UInt64, len: Int, anchorIdx: Int? = nil) {
        let req: [String: Any] = [
            "mode": mode,
            "seed_type": "mem",
            "addr": formatHex(memAddr),
            "len": max(1, len),
            "anchor_idx": anchorIdx ?? selectedIdx,
            "max_steps": 1024
        ]
        executeTaint(req: req)
    }

    func runTaint(mode: String, regName: String, anchorIdx: Int? = nil) {
        let req: [String: Any] = [
            "mode": mode,
            "seed_type": "reg",
            "reg": regName,
            "anchor_idx": anchorIdx ?? selectedIdx,
            "max_steps": 1024
        ]
        executeTaint(req: req)
    }

    private func executeTaint(req: [String: Any]) {
        guard let session else { return }
        taintTask?.cancel()
        taintCancel?.cancel()
        let cancel = CancelHandle()
        taintCancel = cancel
        isRunningTaint = true
        bottomDockTab = .taint
        showBottomDock = true
        timelineMiniMode = false

        taintTask = Task { [weak self] in
            do {
                let rep = try await session.runTaint(reqDict: req, cancel: cancel)
                guard let self, self.taintCancel === cancel, !Task.isCancelled, rep.cancelled != true else {
                    return
                }
                self.taintReport = rep
                self.taintedIndices = Set((rep.hitIndices ?? []).compactMap { $0 >= 0 ? UInt64($0) : nil })
                self.taintRevealToken &+= 1
                self.tableOverlayVersion &+= 1
                self.isRunningTaint = false
                self.showStatus("污点命中 \(rep.steps?.count ?? 0) 步")
            } catch {
                guard let self, self.taintCancel === cancel, !Task.isCancelled else { return }
                self.isRunningTaint = false
                self.showStatus("污点失败: \(error.localizedDescription)")
            }
        }
    }

    func clearTaint() {
        taintTask?.cancel()
        taintCancel?.cancel()
        taintCancel = nil
        isRunningTaint = false
        taintReport = nil
        taintedIndices.removeAll()
        tableOverlayVersion &+= 1
    }

    // MARK: - Decompile

    func runDecompile(memAddr: UInt64, len: Int, anchorIdx: Int? = nil) {
        let anchor = anchorIdx ?? selectedIdx
        lastDecompileSeed = ("mem", memAddr, max(1, min(len, 64)), nil, anchor)
        executeDecompile()
    }

    func runDecompile(regName: String, anchorIdx: Int? = nil) {
        let anchor = anchorIdx ?? selectedIdx
        lastDecompileSeed = ("reg", nil, 8, regName, anchor)
        executeDecompile()
    }

    func rerunLastDecompile() {
        guard lastDecompileSeed != nil else { return }
        executeDecompile()
    }

    private func executeDecompile() {
        guard let session, let seed = lastDecompileSeed else { return }
        decompileTask?.cancel()
        decompileCancel?.cancel()
        let cancel = CancelHandle()
        decompileCancel = cancel
        isRunningDecompile = true
        inspectorTab = .decompile
        showRightInspector = true

        var req: [String: Any] = [
            "seed_type": seed.seedType,
            "anchor_idx": seed.anchorIdx,
            "fold_rodata": decompileFoldRodata,
            "simplify": true,
            "fn_name": "decompiled_slice"
        ]
        if seed.seedType == "mem", let a = seed.addr {
            req["addr"] = formatHex(a)
            req["len"] = seed.len
        } else if let r = seed.reg {
            req["reg"] = r
        }
        if !decompileFromStart {
            if let enclosing = findEnclosingCallNode(for: seed.anchorIdx) {
                req["from_idx"] = enclosing.startIdx
            }
        } else {
            req["from_idx"] = 0
        }

        decompileTask = Task { [weak self] in
            do {
                let rep = try await session.runDecompile(reqDict: req, cancel: cancel)
                guard let self, self.decompileCancel === cancel, !Task.isCancelled, rep.cancelled != true else {
                    return
                }
                self.decompileReport = rep
                self.isRunningDecompile = false
                let v: String
                if rep.verified == true {
                    v = "PASS"
                } else if rep.verified == false {
                    v = "MISMATCH"
                } else {
                    v = "done"
                }
                self.showStatus("反编译 \(rep.rawNodes ?? 0)→\(rep.simplifiedNodes ?? 0) nodes (\(v))")
            } catch {
                guard let self, self.decompileCancel === cancel, !Task.isCancelled else { return }
                self.isRunningDecompile = false
                self.showStatus("反编译失败: \(error.localizedDescription)")
            }
        }
    }

    func findEnclosingCallNode(for idx: Int) -> CallTreeNodeItem? {
        callTreeReport?.nodes
            .filter { $0.startIdx <= idx && idx <= $0.endIdx }
            .max(by: { $0.depth < $1.depth })
    }

    // MARK: - Search

    func executeSearch() {
        guard let session else { return }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchTask?.cancel()
        searchCancel?.cancel()
        let cancel = CancelHandle()
        searchCancel = cancel
        isSearching = true
        bottomDockTab = .search
        showBottomDock = true
        timelineMiniMode = false

        var dict: [String: Any] = ["kind": searchKind, "limit": 300]
        switch searchKind {
        case "ascii": dict["text"] = q
        case "bytes": dict["hex"] = q
        case "addr": dict["addr"] = q; dict["len"] = 8
        case "val": dict["val"] = q
        case "pc": dict["pc"] = q
        default: dict["text"] = q
        }

        searchTask = Task { [weak self] in
            do {
                let rep = try await session.search(queryDict: dict, cancel: cancel)
                guard let self, self.searchCancel === cancel, !Task.isCancelled, !rep.cancelled else {
                    return
                }
                self.searchReport = rep
                self.isSearching = false
            } catch {
                guard let self, self.searchCancel === cancel, !Task.isCancelled else { return }
                self.isSearching = false
                self.showStatus("搜索失败: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Bookmarks

    func toggleBookmark(at idx: Int, pc: UInt64, loc: String) {
        if let existing = bookmarks.firstIndex(where: { $0.idx == idx }) {
            bookmarks.remove(at: existing)
            bookmarkedIndices.remove(idx)
            tableOverlayVersion &+= 1
            showStatus("已移除书签 #\(idx)")
        } else {
            bookmarks.append(TraceBookmark(idx: idx, pc: pc, loc: loc, note: jniTagByIdx[idx] ?? loc))
            bookmarkedIndices.insert(idx)
            tableOverlayVersion &+= 1
            showStatus("已添加书签 #\(idx)")
        }
    }

    // MARK: - Live MCP Event Sync

    func attachMissingElfs(paths: [String]) {
        let existing = Set((info?.attachedElfs ?? []).map { MCPLiveCenter.canonicalPath($0.path) })
        var missing: [(URL, UInt64)] = []
        var seen = existing
        for raw in paths {
            guard FileManager.default.fileExists(atPath: raw) else { continue }
            let canon = MCPLiveCenter.canonicalPath(raw)
            if !seen.contains(canon) {
                seen.insert(canon)
                missing.append((URL(fileURLWithPath: canon), 0))
            }
        }
        if !missing.isEmpty {
            attachElfs(missing)
        }
    }

    func applyLiveMCPEvent(_ event: MCPIncomingEvent) {
        if let elfs = event.elfPaths, !elfs.isEmpty {
            attachMissingElfs(paths: elfs)
        }

        let toolName = event.tool ?? "mcp"

        guard let action = event.action else {
            if let summary = event.summary {
                showStatus(summary)
                presentMCPToast(tool: toolName, detail: summary)
            }
            return
        }

        switch action.kind {
        case "focus_idx":
            if let tab = action.sidebarTab {
                switch tab {
                case "funcs": sidebarTab = .funcs
                case "calltree": sidebarTab = .calltree
                case "strings": sidebarTab = .strings
                case "crypto": sidebarTab = .crypto
                case "bookmarks": sidebarTab = .bookmarks
                default: break
                }
            }
            if let idx = action.idx {
                selectRow(idx, requestScroll: true)
                triggerMCPArrivalSweep(at: idx)
            }
            presentMCPToast(tool: toolName, detail: event.summary ?? "跳转焦点", accentKind: "blue")

        case "show_mem":
            if let seq = action.atSeq, totalInsns > 0 {
                let target = (seq >= totalInsns || seq == Int(UInt32.max)) ? (totalInsns - 1) : max(0, seq)
                selectRow(target, requestScroll: true)
                triggerMCPArrivalSweep(at: target)
            }
            if let addr = action.addr, addr != 0 {
                jumpToAddressInMem(addr, len: action.len)
            }
            presentMCPToast(tool: toolName, detail: event.summary ?? "查看内存", accentKind: "blue")

        case "show_search":
            searchTask?.cancel()
            searchCancel?.cancel()
            isSearching = false
            let hits = action.hits ?? []
            searchReport = SearchReport(cancelled: false, count: hits.count, hits: hits)
            bottomDockTab = .search
            showBottomDock = true
            timelineMiniMode = false
            if let first = hits.first {
                selectRow(first.idx, requestScroll: true)
                triggerMCPArrivalSweep(at: first.idx)
            }
            presentMCPToast(tool: toolName, detail: event.summary ?? "检索命中 \(hits.count) 条", accentKind: "blue")

        case "show_taint":
            if let rep = action.taintReport {
                taintTask?.cancel()
                taintCancel?.cancel()
                isRunningTaint = false
                taintReport = rep
                taintedIndices = Set((rep.hitIndices ?? []).compactMap { $0 >= 0 ? UInt64($0) : nil })
                taintRevealToken &+= 1
                tableOverlayVersion &+= 1
                bottomDockTab = .taint
                showBottomDock = true
                timelineMiniMode = false
                if let anchor = rep.anchorIdx {
                    selectRow(anchor, requestScroll: true)
                    triggerMCPArrivalSweep(at: anchor)
                }
                presentMCPToast(tool: toolName, detail: event.summary ?? "污点分析完成", accentKind: "magenta")
            }

        case "show_decompile":
            if let rep = action.decompileReport {
                decompileTask?.cancel()
                decompileCancel?.cancel()
                isRunningDecompile = false
                decompileReport = rep
                inspectorTab = .decompile
                showRightInspector = true
                if let anchor = rep.anchorIdx {
                    selectRow(anchor, requestScroll: true)
                    triggerMCPArrivalSweep(at: anchor)
                }
                let kind = rep.verified == true ? "green" : (rep.verified == false ? "amber" : "blue")
                presentMCPToast(tool: toolName, detail: event.summary ?? "反编译完成", accentKind: kind)
            }

        case "annotate":
            if let idx = action.idx, totalInsns > 0 {
                let clamped = max(0, min(idx, totalInsns - 1))
                if let note = action.note, !note.isEmpty {
                    let row = session?.fetchRows(startIdx: clamped, count: 1).first
                    let pc = row?.pc ?? 0
                    let loc = row?.moduleLoc.isEmpty == false ? (row?.moduleLoc ?? "#\(clamped)") : "#\(clamped)"
                    if let existing = bookmarks.firstIndex(where: { $0.idx == clamped }) {
                        bookmarks[existing].note = note
                    } else {
                        bookmarks.append(TraceBookmark(idx: clamped, pc: pc, loc: loc, note: note))
                        bookmarkedIndices.insert(clamped)
                    }
                    sidebarTab = .bookmarks
                    tableOverlayVersion &+= 1
                }
                if action.focus ?? true {
                    selectRow(clamped, requestScroll: true)
                    triggerMCPArrivalSweep(at: clamped)
                }
            }
            if let addr = action.memAddr, addr != 0 {
                jumpToAddressInMem(addr, len: action.memLen)
            }
            presentMCPToast(tool: toolName, detail: event.summary ?? "已同步批注", accentKind: "amber")

        default:
            break
        }

        if let summary = event.summary {
            showStatus(summary)
        }
    }

    // MARK: - Copy Markdown Context (⌘⇧C)

    func copyContextMarkdown() {
        var md = "## runidbg Trace Context (`\(fileName)`)\n\n"
        if let info {
            let mods = info.modules.map { "\($0.name)@\(formatHex($0.base))+\(formatHex($0.size))" }.joined(separator: ", ")
            md += "- **Trace**: `\(info.totalInsns)` insns (`level=\(info.level)`, `ext=\(info.extLen)`)\n"
            if !mods.isEmpty { md += "- **Modules**: `\(mods)`\n" }
        }
        md += "- **Anchor**: `#\(selectedIdx)`"
        if let regs = regsSnapshot {
            md += " `\(regs.loc)` (`\(formatHex(regs.pc))`)\n\n"
            let changed = regs.regs.filter { $0.changed }
            if !changed.isEmpty {
                md += "### Changed Registers @ #\(regs.idx)\n"
                for r in changed {
                    let pre = r.pre.map { formatHex($0) } ?? "?"
                    let post = r.post.map { formatHex($0) } ?? "?"
                    md += "- `\(r.name)`: `\(pre)` → `\(post)`\n"
                }
                md += "\n"
            }
        } else {
            md += "\n\n"
        }

        if let session {
            let lo = max(0, selectedIdx - 4)
            let rows = session.fetchRows(startIdx: lo, count: 12)
            if !rows.isEmpty {
                md += "### Disassembly Slice (`#\(lo)..#\(lo + rows.count - 1)`)\n```armasm\n"
                for row in rows {
                    let mark = Int(row.idx) == selectedIdx ? ">" : " "
                    let loc = row.moduleLoc.isEmpty ? formatHex(row.pc) : row.moduleLoc
                    let ann = row.annotation.isEmpty ? "" : "  ; \(row.annotation)"
                    md += "\(mark)#\(row.idx) [\(loc)] \(row.mnemonic) \(row.operands)\(ann)\n"
                }
                md += "```\n\n"
            }
        }

        if let mem = memSnapshot {
            md += "### Memory @ `\(formatHex(mem.addr))` (`\(mem.len)B`, known \(mem.known)/\(mem.len), seq=\(mem.seq))\n```text\n"
            for rowStart in stride(from: 0, to: min(mem.bytes.count, 128), by: 16) {
                let slice = mem.bytes[rowStart..<min(rowStart + 16, mem.bytes.count)]
                let hexPart = slice.map { b in b.map { String(format: "%02x", $0) } ?? "??" }.joined(separator: " ")
                let ascPart = slice.map { b -> String in
                    guard let v = b else { return "." }
                    return (0x20...0x7e).contains(v) ? String(UnicodeScalar(v)) : "."
                }.joined()
                md += "\(formatHex(mem.addr &+ UInt64(rowStart))): \(hexPart.padding(toLength: 47, withPad: " ", startingAt: 0))  |\(ascPart)|\n"
            }
            md += "```\n\n"
        }

        if let dec = decompileReport, let code = dec.cCode, !code.isEmpty {
            md += "### Decompiled Slice (`\(dec.seedDesc ?? "")`, `\(dec.rawNodes ?? 0) -> \(dec.simplifiedNodes ?? 0)` nodes, verified=\(String(describing: dec.verified)))\n```c\n\(code)\n```\n\n"
        }

        if let taint = taintReport, let steps = taint.steps, !steps.isEmpty {
            md += "### Taint Chain (`\(taint.mode ?? "")`, `\(taint.seedDesc ?? "")`, \(steps.count) steps)\n```text\n"
            for st in steps.prefix(24) {
                md += "#\(st.idx) [\(st.loc)] \(st.asm)\n"
            }
            if steps.count > 24 {
                md += "... (\(steps.count - 24) more steps)\n"
            }
            md += "```\n"
        }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        showStatus("已复制上下文")
    }
}

func parseHexOrDec(_ s: String) -> UInt64? {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.hasPrefix("0x") || t.hasPrefix("0X") {
        return UInt64(t.dropFirst(2), radix: 16)
    }
    if t.hasPrefix("#") {
        return UInt64(t.dropFirst())
    }
    return UInt64(t, radix: 10) ?? UInt64(t, radix: 16)
}

@MainActor
@Observable
final class RecentTracesStore {
    static let shared = RecentTracesStore()
    private let key = "runidbg.inspector.recentTraces"
    var urls: [URL] = []

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: key) ?? []
        self.urls = saved
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(url: URL) {
        urls.removeAll { $0.path == url.path }
        urls.insert(url, at: 0)
        if urls.count > 12 { urls = Array(urls.prefix(12)) }
        UserDefaults.standard.set(urls.map(\.path), forKey: key)
    }

    func remove(url: URL) {
        urls.removeAll { $0.path == url.path }
        UserDefaults.standard.set(urls.map(\.path), forKey: key)
    }
}
