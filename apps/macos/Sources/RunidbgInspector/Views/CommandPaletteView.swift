import AppKit
import SwiftUI

private struct PaletteCandidate: Identifiable {
    let id: String
    let icon: String
    let title: String
    let subtitle: String
    let badge: String
    let action: () -> Void
}

/// Xcode Open Quickly 风格 ⌘K 快速跳转浮层（局部 keyDown monitor 绕过 TextField 截获方向键/ESC）
struct CommandPaletteView: View {
    @Bindable var model: TraceDocumentModel
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var keyMonitor: Any?
    @State private var hostWindow: NSWindow?
    @FocusState private var inputFocused: Bool

    var body: some View {
        let items = candidates

        ZStack {
            Color.black.opacity(0.30)
                .ignoresSafeArea()
                .onTapGesture {
                    model.showCommandPalette = false
                }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(InspectorTheme.textSecondary)

                    TextField("跳转 (#seq, 0x地址, 函数, 字符串)…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .foregroundStyle(InspectorTheme.textPrimary)
                        .focused($inputFocused)
                        .onSubmit {
                            activateSelected(items)
                        }

                    Text("ESC")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(InspectorTheme.textMuted)
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 13)

                InspectorHairline()

                if items.isEmpty {
                    Text("无匹配结果")
                        .font(.system(size: 12))
                        .foregroundStyle(InspectorTheme.textMuted)
                        .padding(24)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                    let isSel = idx == selectedIndex
                                    HStack(spacing: 10) {
                                        Image(systemName: item.icon)
                                            .font(.system(size: 12))
                                            .foregroundStyle(isSel ? InspectorTheme.textPrimary : InspectorTheme.textSecondary)
                                            .frame(width: 18)

                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(item.title)
                                                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(InspectorTheme.textPrimary)
                                                .lineLimit(1)
                                            Text(item.subtitle)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .monospacedDigit()
                                                .foregroundStyle(isSel ? InspectorTheme.textPrimary.opacity(0.75) : InspectorTheme.textSecondary)
                                                .lineLimit(1)
                                        }

                                        Spacer()

                                        Text(item.badge)
                                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(isSel ? InspectorTheme.textPrimary.opacity(0.8) : InspectorTheme.textMuted)
                                    }
                                    .id(idx)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(isSel ? InspectorTheme.accentBlue.opacity(0.28) : Color.clear)
                                    )
                                    .hoverRowHighlight(cornerRadius: 7, tint: isSel ? Color.clear : Color.white.opacity(0.05))
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        item.action()
                                        model.showCommandPalette = false
                                    }
                                }
                            }
                            .padding(6)
                        }
                        .frame(maxHeight: 340)
                        .onChange(of: selectedIndex) { _, newIdx in
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                }

                InspectorHairline()
                HStack(spacing: 12) {
                    Text("↑↓ 选择")
                    Text("↩ 跳转")
                    Text("ESC 关闭")
                    Spacer()
                    Text("\(items.count) 项")
                        .monospacedDigit()
                }
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(InspectorTheme.textMuted)
                .padding(.horizontal, 14)
                .frame(height: 22)
            }
            .frame(width: 560)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(InspectorTheme.elevatedBg.opacity(0.62))
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
            }
            .padding(.bottom, 80)
        }
        .onAppear {
            selectedIndex = 0
            hostWindow = NSApp.keyWindow
            DispatchQueue.main.async {
                if hostWindow == nil {
                    hostWindow = NSApp.keyWindow
                }
                inputFocused = true
            }
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let win = hostWindow, event.window !== win {
                return event
            }
            switch event.keyCode {
            case 53: // ESC
                model.showCommandPalette = false
                return nil
            case 125: // Down Arrow
                let count = candidates.count
                if count > 0 {
                    selectedIndex = min(count - 1, selectedIndex + 1)
                }
                return nil
            case 126: // Up Arrow
                selectedIndex = max(0, selectedIndex - 1)
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let mon = keyMonitor {
            NSEvent.removeMonitor(mon)
            keyMonitor = nil
        }
    }

    private func activateSelected(_ items: [PaletteCandidate]) {
        guard !items.isEmpty else { return }
        let idx = max(0, min(selectedIndex, items.count - 1))
        items[idx].action()
        model.showCommandPalette = false
    }

    private var candidates: [PaletteCandidate] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let qLower = q.lowercased()
        var out: [PaletteCandidate] = []

        if q.hasPrefix("#"), let num = Int(q.dropFirst()), num >= 0, num < model.totalInsns {
            out.append(PaletteCandidate(
                id: "seq-\(num)",
                icon: "arrow.right",
                title: "#\(num)",
                subtitle: "跳转到指令序号",
                badge: "SEQ",
                action: { model.selectRow(num, requestScroll: true) }
            ))
        } else if !q.isEmpty, let num = Int(q), num >= 0, num < model.totalInsns {
            out.append(PaletteCandidate(
                id: "seq-plain-\(num)",
                icon: "arrow.right",
                title: "#\(num)",
                subtitle: "跳转到指令序号",
                badge: "SEQ",
                action: { model.selectRow(num, requestScroll: true) }
            ))
        }

        if qLower.hasPrefix("0x"), let addr = parseHexOrDec(q), addr != 0 {
            out.append(PaletteCandidate(
                id: "mem-\(addr)",
                icon: "memorychip",
                title: formatHex(addr),
                subtitle: "查看当前 #\(model.selectedIdx) 内存快照",
                badge: "MEM",
                action: { model.jumpToAddressInMem(addr) }
            ))
            out.append(PaletteCandidate(
                id: "pc-search-\(addr)",
                icon: "magnifyingglass",
                title: formatHex(addr),
                subtitle: "搜索 PC 执行记录",
                badge: "PC",
                action: {
                    model.searchKind = "pc"
                    model.searchQuery = formatHex(addr)
                    model.executeSearch()
                }
            ))
        }

        let extCap = qLower.isEmpty ? 8 : 14
        let fnCap = qLower.isEmpty ? 12 : 18
        let bmCap = 8
        let strCap = 10
        let cryptoCap = 6

        if let exts = model.funcsReport?.externalCalls {
            var added = 0
            for ext in exts where qLower.isEmpty || ext.name.localizedCaseInsensitiveContains(qLower) {
                out.append(PaletteCandidate(
                    id: "ext-\(ext.id)",
                    icon: "bolt",
                    title: ext.name,
                    subtitle: "#\(ext.firstIdx) · ×\(ext.callCount)",
                    badge: ext.kind.uppercased(),
                    action: { model.selectRow(ext.firstIdx, requestScroll: true) }
                ))
                added += 1
                if added >= extCap { break }
            }
        }

        if let funcs = model.funcsReport?.functions {
            var added = 0
            for fn in funcs where qLower.isEmpty
                || fn.loc.localizedCaseInsensitiveContains(qLower)
                || (fn.symbolName?.localizedCaseInsensitiveContains(qLower) ?? false) {
                out.append(PaletteCandidate(
                    id: "fn-\(fn.entryPc)",
                    icon: "function",
                    title: fn.symbolName ?? fn.loc,
                    subtitle: "\(fn.loc) · \(fn.totalInsns) insns (\(String(format: "%.1f%%", fn.pct)))",
                    badge: "FUNC",
                    action: { model.selectRow(fn.firstIdx, requestScroll: true) }
                ))
                added += 1
                if added >= fnCap { break }
            }
        }

        do {
            var added = 0
            for bm in model.bookmarks where qLower.isEmpty
                || bm.note.localizedCaseInsensitiveContains(qLower)
                || bm.loc.localizedCaseInsensitiveContains(qLower) {
                out.append(PaletteCandidate(
                    id: "bm-\(bm.id)",
                    icon: "bookmark",
                    title: bm.note,
                    subtitle: "#\(bm.idx) · \(bm.loc)",
                    badge: "MARK",
                    action: { model.selectRow(bm.idx, requestScroll: true) }
                ))
                added += 1
                if added >= bmCap { break }
            }
        }

        if !qLower.isEmpty, let strs = model.stringsReport?.strings {
            var added = 0
            for s in strs where s.value.localizedCaseInsensitiveContains(qLower) {
                out.append(PaletteCandidate(
                    id: "str-\(s.id)",
                    icon: "textformat.abc",
                    title: "\"\(s.value)\"",
                    subtitle: "#\(s.idx) · \(formatHex(s.addr))",
                    badge: "STR",
                    action: {
                        model.selectRow(s.idx, requestScroll: true)
                        model.jumpToAddressInMem(s.addr, len: max(64, s.byteLen))
                    }
                ))
                added += 1
                if added >= strCap { break }
            }
        }

        if let groups = model.cryptoReport?.groups {
            var added = 0
            for g in groups where qLower.isEmpty || g.algorithm.localizedCaseInsensitiveContains(qLower) {
                out.append(PaletteCandidate(
                    id: "cry-\(g.id)",
                    icon: "lock.shield",
                    title: g.algorithm,
                    subtitle: "#\(g.startIdx)..#\(g.endIdx) · ×\(g.hitCount)",
                    badge: "CRYPTO",
                    action: { model.selectRow(g.startIdx, requestScroll: true) }
                ))
                added += 1
                if added >= cryptoCap { break }
            }
        }

        return Array(out.prefix(48))
    }
}
