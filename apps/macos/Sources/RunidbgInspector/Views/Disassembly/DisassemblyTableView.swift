import AppKit
import QuartzCore
import SwiftUI

/// 基于 AppKit `NSTableView` 的 120Hz 百万行虚拟化 ARM64 反汇编视图
struct DisassemblyTableView: NSViewRepresentable {
    let model: TraceDocumentModel
    let totalInsns: Int
    let selectedIdx: Int
    let scrollRequestToken: Int
    let tableDataVersion: Int
    let tableOverlayVersion: Int
    let mcpArrivalRowIdx: Int?
    let mcpArrivalToken: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.backgroundColor = InspectorTheme.nsCanvasBg
        scrollView.drawsBackground = true
        scrollView.focusRingType = .none

        let table = DisasmNSTableView()
        table.backgroundColor = InspectorTheme.nsCanvasBg
        table.gridStyleMask = []
        table.rowHeight = 22
        table.intercellSpacing = NSSize(width: 6, height: 0)
        table.allowsColumnReordering = false
        table.allowsColumnResizing = true
        table.allowsMultipleSelection = false
        table.selectionHighlightStyle = .regular
        table.usesAlternatingRowBackgroundColors = false
        table.style = .plain
        table.focusRingType = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle

        // 自定义 28pt 暗色表头，与左右侧栏 28pt 顶部栏无缝对齐
        let headerView = DisasmTableHeaderView(frame: NSRect(x: 0, y: 0, width: 740, height: 28))
        table.headerView = headerView

        let cols: [(String, String, CGFloat, CGFloat, NSTextAlignment, NSTableColumn.ResizingOptions)] = [
            ("seq", "#Seq", 64, 54, .right, .userResizingMask),
            ("loc", "Location", 150, 108, .left, .userResizingMask),
            ("mnem", "Insn", 58, 48, .left, .userResizingMask),
            ("ops", "Operands", 184, 120, .left, .userResizingMask),
            ("ann", "Delta / Memory / JNI", 280, 160, .left, [.userResizingMask, .autoresizingMask])
        ]
        for (id, title, width, minW, align, mask) in cols {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            col.minWidth = minW
            col.resizingMask = mask
            let cell = DisasmTableHeaderCell(textCell: title)
            cell.alignment = align
            col.headerCell = cell
            table.addTableColumn(col)
        }

        let coordinator = context.coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        table.contextMenuProvider = { [weak coordinator] row in
            coordinator?.buildContextMenu(for: row)
        }
        table.keyNavHandler = { [weak coordinator] delta in
            coordinator?.moveSelection(by: delta)
        }
        coordinator.tableView = table
        coordinator.scrollView = scrollView

        scrollView.documentView = table
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let modelChanged = coordinator.model !== model
        coordinator.model = model

        if modelChanged || coordinator.lastDataVersion != tableDataVersion {
            coordinator.lastDataVersion = tableDataVersion
            coordinator.lastOverlayVersion = tableOverlayVersion
            coordinator.clearCache()
            coordinator.suppressSelectionCallback = true
            coordinator.tableView?.reloadData()
            coordinator.tableView?.tile()
            coordinator.suppressSelectionCallback = false
        } else if coordinator.lastOverlayVersion != tableOverlayVersion {
            // 仅污点/书签覆盖层变更：保留 64 页反汇编 LRU 缓存，只刷新可见行
            coordinator.lastOverlayVersion = tableOverlayVersion
            coordinator.refreshVisibleOverlay()
        }

        if let table = coordinator.tableView, totalInsns > 0 {
            let clamped = max(0, min(selectedIdx, totalInsns - 1))
            if table.selectedRow != clamped {
                let prevRow = table.selectedRow
                coordinator.suppressSelectionCallback = true
                table.selectRowIndexes(IndexSet(integer: clamped), byExtendingSelection: false)
                coordinator.suppressSelectionCallback = false
                coordinator.refreshSelectionRowColors(previousRow: prevRow, currentRow: clamped)
            }

            if coordinator.lastScrollToken != scrollRequestToken {
                if nsView.contentView.bounds.height <= 0 {
                    // 首次挂载尚未完成布局：延迟重试，避免吞掉冷启动 MCP 跳转
                    coordinator.scheduleDeferredScroll(targetRow: clamped, token: scrollRequestToken)
                } else {
                    coordinator.lastScrollToken = scrollRequestToken
                    coordinator.performScroll(toRow: clamped, in: nsView, table: table)
                }
            }

            if coordinator.lastArrivalToken != mcpArrivalToken {
                coordinator.lastArrivalToken = mcpArrivalToken
                if let arrivalRow = mcpArrivalRowIdx {
                    coordinator.triggerArrivalSweep(onRow: arrivalRow)
                }
            }
        }
    }

    // MARK: - Coordinator (True LRU Chunk Cache + Operand Cache + DataSource + Delegate)

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var model: TraceDocumentModel
        weak var tableView: DisasmNSTableView?
        weak var scrollView: NSScrollView?
        var lastScrollToken: Int = -1
        var lastDataVersion: Int = -1
        var lastOverlayVersion: Int = -1
        var lastArrivalToken: Int = -1
        var suppressSelectionCallback = false

        private let pageSize = 256
        private let maxCachedPages = 64
        private var pageCache: [Int: [DisasmRow]] = [:]
        private var pageOrder: [Int] = []
        private var operandAttrCache: [String: NSAttributedString] = [:]

        init(model: TraceDocumentModel) {
            self.model = model
        }

        func clearCache() {
            pageCache.removeAll()
            pageOrder.removeAll()
            operandAttrCache.removeAll()
        }

        func refreshVisibleOverlay() {
            guard let table = tableView else { return }
            let vis = table.rows(in: table.visibleRect)
            guard vis.length > 0 else { return }
            let rowIdxSet = IndexSet(integersIn: vis.location..<(vis.location + vis.length))
            for r in rowIdxSet {
                if let rv = table.rowView(atRow: r, makeIfNecessary: false) as? DisasmRowView {
                    rv.isTainted = model.taintedIndices.contains(UInt64(r))
                    rv.isBookmarked = model.bookmarkedIndices.contains(r)
                }
            }
            suppressSelectionCallback = true
            table.reloadData(forRowIndexes: rowIdxSet, columnIndexes: IndexSet([0, 4]))
            suppressSelectionCallback = false
        }

        func refreshSelectionRowColors(previousRow: Int, currentRow: Int) {
            guard let table = tableView else { return }
            var rowsToRefresh = IndexSet()
            if previousRow >= 0 && previousRow < model.totalInsns {
                rowsToRefresh.insert(previousRow)
            }
            if currentRow >= 0 && currentRow < model.totalInsns {
                rowsToRefresh.insert(currentRow)
            }
            guard !rowsToRefresh.isEmpty else { return }
            suppressSelectionCallback = true
            table.reloadData(forRowIndexes: rowsToRefresh, columnIndexes: IndexSet([0, 1]))
            suppressSelectionCallback = false
        }

        func scheduleDeferredScroll(targetRow: Int, token: Int) {
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      let scrollView = self.scrollView,
                      let table = self.tableView,
                      self.lastScrollToken != token else { return }
                if scrollView.contentView.bounds.height > 0 {
                    self.lastScrollToken = token
                    self.performScroll(toRow: targetRow, in: scrollView, table: table)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) { [weak self] in
                        guard let self,
                              let sv = self.scrollView,
                              let tv = self.tableView,
                              self.lastScrollToken != token,
                              sv.contentView.bounds.height > 0 else { return }
                        self.lastScrollToken = token
                        self.performScroll(toRow: targetRow, in: sv, table: tv)
                    }
                }
            }
        }

        func performScroll(toRow clamped: Int, in nsView: NSScrollView, table: NSTableView) {
            table.tile()
            let rowRect = table.rect(ofRow: clamped)
            let clipBounds = nsView.contentView.bounds
            let insets = nsView.contentView.contentInsets
            let visibleHeight = clipBounds.height
            let usableHeight = max(1, visibleHeight - insets.top - insets.bottom)
            let minY = -insets.top
            let maxY = max(minY, table.bounds.height - visibleHeight + insets.bottom)
            let desiredY = max(minY, min(maxY, rowRect.midY - insets.top - usableHeight * 0.42))
            let delta = abs(desiredY - clipBounds.origin.y)
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

            if delta > 64 && !reduceMotion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = min(0.28, max(0.16, Double(delta) / 3400.0))
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    nsView.contentView.animator().setBoundsOrigin(NSPoint(x: clipBounds.origin.x, y: desiredY))
                } completionHandler: {
                    Task { @MainActor in
                        nsView.reflectScrolledClipView(nsView.contentView)
                    }
                }
            } else {
                nsView.contentView.setBoundsOrigin(NSPoint(x: clipBounds.origin.x, y: desiredY))
                nsView.reflectScrolledClipView(nsView.contentView)
            }
        }

        func triggerArrivalSweep(onRow row: Int) {
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(140)) { [weak self] in
                guard let table = self?.tableView,
                      row >= 0,
                      row < table.numberOfRows,
                      let rv = table.rowView(atRow: row, makeIfNecessary: false) as? DisasmRowView else {
                    return
                }
                rv.playArrivalSweep()
            }
        }

        private func cachedOperandAttr(_ operands: String) -> NSAttributedString {
            if let hit = operandAttrCache[operands] {
                return hit
            }
            let attr = InspectorTheme.highlightARM64Operands(operands)
            if operandAttrCache.count >= 2048 {
                operandAttrCache.removeAll(keepingCapacity: true)
            }
            operandAttrCache[operands] = attr
            return attr
        }

        private func rowData(at row: Int) -> DisasmRow? {
            guard let session = model.session, row >= 0, row < session.totalInsns else {
                return nil
            }
            let pageIdx = row / pageSize
            let offset = row % pageSize
            if let page = pageCache[pageIdx] {
                if let pos = pageOrder.firstIndex(of: pageIdx) {
                    pageOrder.remove(at: pos)
                    pageOrder.append(pageIdx)
                }
                return offset < page.count ? page[offset] : nil
            }
            let fetched = session.fetchRows(startIdx: pageIdx * pageSize, count: pageSize)
            if !fetched.isEmpty {
                pageCache[pageIdx] = fetched
                pageOrder.append(pageIdx)
                if pageOrder.count > maxCachedPages {
                    let evict = pageOrder.removeFirst()
                    pageCache.removeValue(forKey: evict)
                }
            }
            return offset < fetched.count ? fetched[offset] : nil
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            model.totalInsns
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let rowId = NSUserInterfaceItemIdentifier("DisasmRowView")
            let rv = (tableView.makeView(withIdentifier: rowId, owner: nil) as? DisasmRowView) ?? {
                let created = DisasmRowView()
                created.identifier = rowId
                return created
            }()
            rv.isTainted = model.taintedIndices.contains(UInt64(row))
            rv.isBookmarked = model.bookmarkedIndices.contains(row)
            rv.isAltRow = (row % 2) == 1
            return rv
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let colId = tableColumn?.identifier else { return nil }
            let cellId = NSUserInterfaceItemIdentifier("cell_\(colId.rawValue)")
            let tf: NSTextField
            if let reused = tableView.makeView(withIdentifier: cellId, owner: nil) as? NSTextField {
                tf = reused
            } else {
                tf = NSTextField(labelWithString: "")
                tf.identifier = cellId
                tf.lineBreakMode = .byTruncatingTail
                tf.maximumNumberOfLines = 1
                tf.font = InspectorTheme.monoFont
                tf.backgroundColor = .clear
                tf.isBezeled = false
                tf.isEditable = false
                tf.isSelectable = false
            }

            guard let data = rowData(at: row) else {
                tf.stringValue = ""
                return tf
            }

            let isSelectedRow = (row == model.selectedIdx)

            switch colId.rawValue {
            case "seq":
                let isBookmarked = model.bookmarkedIndices.contains(row)
                tf.stringValue = "#\(data.idx)"
                tf.font = (isBookmarked || isSelectedRow) ? InspectorTheme.monoBoldFont : InspectorTheme.monoSmallFont
                if isBookmarked {
                    tf.textColor = InspectorTheme.nsSelectionBar
                } else if isSelectedRow {
                    tf.textColor = InspectorTheme.nsTextPrimary
                } else {
                    tf.textColor = InspectorTheme.nsTextMuted
                }
                tf.alignment = .right

            case "loc":
                tf.alignment = .left
                tf.font = InspectorTheme.monoSmallFont
                if !data.moduleLoc.isEmpty {
                    tf.stringValue = data.moduleLoc
                    tf.textColor = isSelectedRow ? InspectorTheme.nsTextPrimary : InspectorTheme.nsTextSecondary
                } else {
                    tf.stringValue = formatHex(data.pc)
                    tf.textColor = isSelectedRow ? InspectorTheme.nsTextPrimary : InspectorTheme.nsTextMuted
                }

            case "mnem":
                tf.alignment = .left
                tf.font = data.isCall || data.isRet ? InspectorTheme.monoBoldFont : InspectorTheme.monoFont
                tf.stringValue = data.mnemonic
                tf.textColor = InspectorTheme.mnemonicColor(flags: data.flags, mnemonic: data.mnemonic)

            case "ops":
                tf.alignment = .left
                tf.attributedStringValue = cachedOperandAttr(data.operands)

            case "ann":
                tf.alignment = .left
                tf.attributedStringValue = buildAnnotationAttributedString(data: data, row: row)

            default:
                tf.stringValue = ""
            }
            return tf
        }

        private func buildAnnotationAttributedString(data: DisasmRow, row: Int) -> NSAttributedString {
            let out = NSMutableAttributedString()
            if data.isCall, let jni = model.jniTagByIdx[row] ?? model.jniTagByCallerPc[data.pc] {
                out.append(
                    NSAttributedString(
                        string: "[JNI] \(jni)  ",
                        attributes: [
                            .font: InspectorTheme.monoBoldFont,
                            .foregroundColor: InspectorTheme.nsJniGold
                        ]
                    )
                )
            }
            if !data.annotation.isEmpty {
                let col: NSColor
                if data.isHle {
                    col = InspectorTheme.nsHleSteel
                } else if data.isMemWrite {
                    col = InspectorTheme.nsMemWriteCyan
                } else if data.isMemRead {
                    col = InspectorTheme.nsMemReadViolet
                } else {
                    col = InspectorTheme.nsTextSecondary
                }
                out.append(
                    NSAttributedString(
                        string: data.annotation,
                        attributes: [
                            .font: InspectorTheme.monoSmallFont,
                            .foregroundColor: col
                        ]
                    )
                )
            }
            return out
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !suppressSelectionCallback, let table = tableView else { return }
            let row = table.selectedRow
            if row >= 0 && row < model.totalInsns && row != model.selectedIdx {
                let prev = model.selectedIdx
                model.selectRow(row, pushHistory: false, requestScroll: false)
                refreshSelectionRowColors(previousRow: prev, currentRow: row)
            }
        }

        func moveSelection(by delta: Int) {
            guard model.totalInsns > 0 else { return }
            let prev = model.selectedIdx
            let next = max(0, min(model.totalInsns - 1, prev + delta))
            model.selectRow(next, pushHistory: false, requestScroll: false)
            refreshSelectionRowColors(previousRow: prev, currentRow: next)
            tableView?.scrollRowToVisible(next)
        }

        // MARK: - Native Context Menu

        func buildContextMenu(for row: Int) -> NSMenu? {
            guard let data = rowData(at: row) else { return nil }
            let menu = NSMenu(title: "#\(row)")

            if data.memAddr != 0 {
                let sz = max(1, Int(data.memSize))
                let memHexItem = NSMenuItem(
                    title: "查看内存 \(formatHex(data.memAddr)) (\(sz)B)",
                    action: #selector(menuInspectMem(_:)),
                    keyEquivalent: ""
                )
                memHexItem.target = self
                memHexItem.representedObject = [data.memAddr, UInt64(max(64, sz)), UInt64(row)]
                menu.addItem(memHexItem)

                let bwdMem = NSMenuItem(
                    title: "反向污点 mem[\(formatHex(data.memAddr))+\(sz)]",
                    action: #selector(menuTaintMemBackward(_:)),
                    keyEquivalent: ""
                )
                bwdMem.target = self
                bwdMem.representedObject = [data.memAddr, UInt64(sz), UInt64(row)]
                menu.addItem(bwdMem)

                let fwdMem = NSMenuItem(
                    title: "前向污点 mem[\(formatHex(data.memAddr))+\(sz)]",
                    action: #selector(menuTaintMemForward(_:)),
                    keyEquivalent: ""
                )
                fwdMem.target = self
                fwdMem.representedObject = [data.memAddr, UInt64(sz), UInt64(row)]
                menu.addItem(fwdMem)

                let decMem = NSMenuItem(
                    title: "反编译 mem[\(formatHex(data.memAddr))+\(sz)]",
                    action: #selector(menuDecompileMem(_:)),
                    keyEquivalent: ""
                )
                decMem.target = self
                decMem.representedObject = [data.memAddr, UInt64(sz), UInt64(row)]
                menu.addItem(decMem)

                menu.addItem(.separator())
            }

            if let firstReg = extractFirstReg(from: data.operands) {
                let bwdReg = NSMenuItem(
                    title: "反向污点 \(firstReg)",
                    action: #selector(menuTaintRegBackward(_:)),
                    keyEquivalent: ""
                )
                bwdReg.target = self
                bwdReg.representedObject = (firstReg, row)
                menu.addItem(bwdReg)

                let decReg = NSMenuItem(
                    title: "反编译 \(firstReg)",
                    action: #selector(menuDecompileReg(_:)),
                    keyEquivalent: ""
                )
                decReg.target = self
                decReg.representedObject = (firstReg, row)
                menu.addItem(decReg)

                menu.addItem(.separator())
            }

            let bmItem = NSMenuItem(
                title: model.bookmarkedIndices.contains(row) ? "移除书签 #\(row)" : "添加书签 #\(row)",
                action: #selector(menuToggleBookmark(_:)),
                keyEquivalent: ""
            )
            bmItem.target = self
            bmItem.representedObject = (row, data.pc, data.moduleLoc.isEmpty ? formatHex(data.pc) : data.moduleLoc)
            menu.addItem(bmItem)

            let copyCtx = NSMenuItem(
                title: "复制上下文",
                action: #selector(menuCopyContext(_:)),
                keyEquivalent: ""
            )
            copyCtx.target = self
            copyCtx.representedObject = row
            menu.addItem(copyCtx)

            return menu
        }

        private func extractFirstReg(from operands: String) -> String? {
            let first = operands.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            let lower = first.lowercased()
            if lower.hasPrefix("w") || lower.hasPrefix("x") {
                let rest = lower.dropFirst()
                if let n = Int(rest), (0...30).contains(n) {
                    return "x\(n)"
                }
            }
            if lower == "sp" { return "sp" }
            return nil
        }

        @objc private func menuInspectMem(_ sender: NSMenuItem) {
            guard let arr = sender.representedObject as? [UInt64], arr.count == 3 else { return }
            model.selectRow(Int(arr[2]), pushHistory: false, requestScroll: false)
            model.jumpToAddressInMem(arr[0], len: Int(arr[1]))
        }

        @objc private func menuTaintMemBackward(_ sender: NSMenuItem) {
            guard let arr = sender.representedObject as? [UInt64], arr.count == 3 else { return }
            model.runTaint(mode: "backward", memAddr: arr[0], len: Int(arr[1]), anchorIdx: Int(arr[2]))
        }

        @objc private func menuTaintMemForward(_ sender: NSMenuItem) {
            guard let arr = sender.representedObject as? [UInt64], arr.count == 3 else { return }
            model.runTaint(mode: "forward", memAddr: arr[0], len: Int(arr[1]), anchorIdx: Int(arr[2]))
        }

        @objc private func menuDecompileMem(_ sender: NSMenuItem) {
            guard let arr = sender.representedObject as? [UInt64], arr.count == 3 else { return }
            model.runDecompile(memAddr: arr[0], len: Int(arr[1]), anchorIdx: Int(arr[2]))
        }

        @objc private func menuTaintRegBackward(_ sender: NSMenuItem) {
            guard let pair = sender.representedObject as? (String, Int) else { return }
            model.runTaint(mode: "backward", regName: pair.0, anchorIdx: pair.1)
        }

        @objc private func menuDecompileReg(_ sender: NSMenuItem) {
            guard let pair = sender.representedObject as? (String, Int) else { return }
            model.runDecompile(regName: pair.0, anchorIdx: pair.1)
        }

        @objc private func menuToggleBookmark(_ sender: NSMenuItem) {
            guard let tup = sender.representedObject as? (Int, UInt64, String) else { return }
            model.toggleBookmark(at: tup.0, pc: tup.1, loc: tup.2)
            tableView?.reloadData(forRowIndexes: IndexSet(integer: tup.0), columnIndexes: IndexSet(integer: 0))
            if let rv = tableView?.rowView(atRow: tup.0, makeIfNecessary: false) as? DisasmRowView {
                rv.isBookmarked = model.bookmarkedIndices.contains(tup.0)
            }
        }

        @objc private func menuCopyContext(_ sender: NSMenuItem) {
            if let row = sender.representedObject as? Int {
                model.selectRow(row, pushHistory: false, requestScroll: false)
            }
            model.copyContextMarkdown()
        }
    }
}

// MARK: - Custom 28pt Pro Dark Table Header

private final class DisasmTableHeaderView: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        InspectorTheme.nsHeaderBg.setFill()
        dirtyRect.fill()
        super.draw(dirtyRect)
        InspectorTheme.nsHeaderHairline.setFill()
        NSRect(x: dirtyRect.minX, y: bounds.height - 0.5, width: dirtyRect.width, height: 0.5).fill()
    }
}

private final class DisasmTableHeaderCell: NSTableHeaderCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        InspectorTheme.nsHeaderBg.setFill()
        cellFrame.fill()

        let para = NSMutableParagraphStyle()
        para.alignment = alignment
        para.lineBreakMode = .byTruncatingTail

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: InspectorTheme.nsTextSecondary,
            .paragraphStyle: para
        ]
        let textRect = cellFrame.insetBy(dx: 5, dy: 6)
        (stringValue as NSString).draw(in: textRect, withAttributes: attrs)

        // Subtle column divider tick
        InspectorTheme.nsHeaderHairline.setFill()
        NSRect(x: cellFrame.maxX - 0.5, y: 7, width: 0.5, height: max(4, cellFrame.height - 14)).fill()
    }
}

// MARK: - Table View & Row View (with MCP Arrival Sweep)

final class DisasmNSTableView: NSTableView {
    var contextMenuProvider: ((Int) -> NSMenu?)?
    var keyNavHandler: ((Int) -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        let row = self.row(at: pt)
        guard row >= 0 else { return nil }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        return contextMenuProvider?(row)
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if mods.isEmpty, let chars = event.charactersIgnoringModifiers?.lowercased() {
            if chars == "j" {
                keyNavHandler?(1)
                return
            } else if chars == "k" {
                keyNavHandler?(-1)
                return
            }
        }
        super.keyDown(with: event)
    }
}

final class DisasmRowView: NSTableRowView {
    var isTainted: Bool = false {
        didSet { if oldValue != isTainted { needsDisplay = true } }
    }
    var isBookmarked: Bool = false {
        didSet { if oldValue != isBookmarked { needsDisplay = true } }
    }
    var isAltRow: Bool = false {
        didSet { if oldValue != isAltRow { needsDisplay = true } }
    }

    private var sweepLayer: CAGradientLayer?

    override func prepareForReuse() {
        super.prepareForReuse()
        isTainted = false
        isBookmarked = false
        isAltRow = false
        sweepLayer?.removeFromSuperlayer()
        sweepLayer = nil
    }

    /// MCP 落点光扫演出：420ms 水平高光扫过目标指令行 + 渐隐收束
    func playArrivalSweep() {
        wantsLayer = true
        guard let hostLayer = self.layer else { return }
        sweepLayer?.removeFromSuperlayer()

        let w = max(bounds.width, 200)
        let h = bounds.height
        let grad = CAGradientLayer()
        grad.frame = CGRect(x: -w * 0.45, y: 0, width: w * 0.55, height: h)
        grad.startPoint = CGPoint(x: 0.0, y: 0.5)
        grad.endPoint = CGPoint(x: 1.0, y: 0.5)
        grad.colors = [
            NSColor.clear.cgColor,
            InspectorTheme.nsSelectionBar.withAlphaComponent(0.30).cgColor,
            InspectorTheme.nsRegIce.withAlphaComponent(0.18).cgColor,
            NSColor.clear.cgColor
        ]
        grad.locations = [0.0, 0.45, 0.72, 1.0]
        hostLayer.addSublayer(grad)
        sweepLayer = grad

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak grad] in
            grad?.removeFromSuperlayer()
            if self?.sweepLayer === grad {
                self?.sweepLayer = nil
            }
        }

        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = -w * 0.25
        move.toValue = w * 1.25
        move.duration = 0.42
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 1.0, 0.85, 0.0]
        fade.keyTimes = [0.0, 0.18, 0.75, 1.0]
        fade.duration = 0.42

        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = 0.42
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        grad.add(group, forKey: "mcpArrivalSweep")
        CATransaction.commit()
    }

    override func drawBackground(in dirtyRect: NSRect) {
        let bg = isAltRow ? InspectorTheme.nsAltRowBg : InspectorTheme.nsCanvasBg
        bg.setFill()
        dirtyRect.fill()

        if isTainted {
            InspectorTheme.nsTaintTintBg.setFill()
            dirtyRect.fill()
            InspectorTheme.nsTaintBar.setFill()
            NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill()
        }
        if isBookmarked {
            let x: CGFloat = isTainted ? 3.5 : 0
            InspectorTheme.nsSelectionBar.withAlphaComponent(0.9).setFill()
            NSRect(x: x, y: 3, width: 2.5, height: max(4, bounds.height - 6)).fill()
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        let bg = isEmphasized ? InspectorTheme.nsSelectionBg : InspectorTheme.nsInactiveSelectionBg
        bg.setFill()
        dirtyRect.fill()
        var offsetX: CGFloat = 0
        if isEmphasized {
            InspectorTheme.nsSelectionBar.setFill()
            NSRect(x: 0, y: 0, width: 2.5, height: bounds.height).fill()
            offsetX = 2.5
        }
        if isTainted {
            InspectorTheme.nsTaintBar.setFill()
            NSRect(x: offsetX, y: 0, width: 2.5, height: bounds.height).fill()
            offsetX += 2.5
        }
        if isBookmarked {
            InspectorTheme.nsJniGold.withAlphaComponent(0.9).setFill()
            NSRect(x: offsetX, y: 3, width: 2, height: max(4, bounds.height - 6)).fill()
        }
    }
}
