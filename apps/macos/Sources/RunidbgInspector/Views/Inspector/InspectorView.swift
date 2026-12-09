import AppKit
import SwiftUI

/// 右侧 Inspector：「状态」（寄存器 Diff + 内存 Hex 上下同屏）与「反编译」（全高伪 C，独立子视图隔离重绘）
struct InspectorView: View {
    @Bindable var model: TraceDocumentModel
    @Namespace private var inspectorTabNS

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            InspectorHairline()

            switch model.inspectorTab {
            case .state:
                VSplitView {
                    RegsPanelView(model: model)
                        .frame(maxWidth: .infinity, minHeight: 110, maxHeight: .infinity)
                    MemoryHexPanelView(model: model)
                        .frame(maxWidth: .infinity, minHeight: 110, maxHeight: .infinity)
                }
            case .decompile:
                DecompilePanelView(model: model)
            }
        }
        .background(InspectorTheme.elevatedBg)
    }

    // MARK: - Clean 2-Mode Segmented Bar

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(InspectorTab.allCases) { tab in
                let active = model.inspectorTab == tab
                Button {
                    withAnimation(MotionCurve.tabGlide) {
                        model.inspectorTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                        Text(tab == .state ? "寄存器 · 内存" : tab.rawValue)
                            .font(.system(size: 11, weight: active ? .semibold : .regular))
                        if tab == .decompile, let rep = model.decompileReport, rep.verified == true {
                            Circle()
                                .fill(InspectorTheme.passEmerald)
                                .frame(width: 5, height: 5)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(active ? InspectorTheme.textPrimary : InspectorTheme.textSecondary)
                    .padding(.vertical, 4)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.white.opacity(0.10))
                                .matchedGeometryEffect(id: "inspectorActivePill", in: inspectorTabNS)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(Color.white.opacity(0.04))
        )
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(InspectorTheme.panelHeaderBg)
    }
}

// MARK: - 1. Isolated Registers Diff Panel

private struct RegsPanelView: View {
    @Bindable var model: TraceDocumentModel
    @State private var onlyChangedRegs = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("寄存器")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(InspectorTheme.textSecondary)
                if let snap = model.regsSnapshot {
                    Text("#\(snap.idx)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(InspectorTheme.accentBlue)
                        .contentTransition(.numericText())
                        .animation(MotionCurve.numericTick, value: snap.idx)
                    Text(snap.loc)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(InspectorTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if snap.postAvailable == false {
                        Text("末行")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(InspectorTheme.textMuted)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 3))
                            .help("末条指令无后续状态，仅展示执行前寄存器值")
                    }
                }
                Spacer(minLength: 4)
                Toggle("仅变更", isOn: $onlyChangedRegs)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 10.5))
                    .foregroundStyle(InspectorTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(InspectorTheme.canvasBg.opacity(0.45))

            InspectorHairline()

            if let snap = model.regsSnapshot {
                let items = onlyChangedRegs ? snap.regs.filter(\.changed) : snap.regs
                if items.isEmpty {
                    VStack(spacing: 4) {
                        Text("无寄存器变更")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(InspectorTheme.textSecondary)
                        Text("取消勾选「仅变更」查看全部")
                            .font(.system(size: 11))
                            .foregroundStyle(InspectorTheme.textMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(items) { reg in
                                regRow(reg, idx: snap.idx)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 4)
                    }
                }
            } else {
                Spacer()
                ProgressView()
                    .controlSize(.small)
                Spacer()
            }
        }
    }

    private func regRow(_ reg: RegDiffItem, idx: Int) -> some View {
        let displayVal = reg.post ?? reg.pre
        let looksLikePtr: Bool = {
            guard let v = displayVal else { return false }
            return v >= 0x10000 && v < 0xffff_ffff_ffff_0000
        }()

        return HStack(spacing: 6) {
            Text(reg.name)
                .font(.system(size: 11.5, weight: reg.changed ? .semibold : .medium, design: .monospaced))
                .foregroundStyle(reg.changed ? InspectorTheme.callAmber : InspectorTheme.regIce)
                .frame(width: 34, alignment: .leading)

            if reg.changed {
                VStack(alignment: .leading, spacing: 1) {
                    if let pre = reg.pre {
                        Text(formatHex(pre, pad: 16))
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(InspectorTheme.textMuted)
                            .strikethrough(color: InspectorTheme.textMuted.opacity(0.55))
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(InspectorTheme.callAmber)
                        Text(reg.post.map { formatHex($0, pad: 16) } ?? "?")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(InspectorTheme.textPrimary)
                            .contentTransition(.numericText())
                    }
                }
            } else {
                Text(displayVal.map { formatHex($0, pad: 16) } ?? "—")
                    .font(.system(size: 11.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(displayVal == 0 ? InspectorTheme.textMuted : InspectorTheme.textPrimary)
            }

            Spacer(minLength: 4)

            if looksLikePtr, let ptr = displayVal {
                Button {
                    model.jumpToAddressInMem(ptr)
                } label: {
                    Image(systemName: "memorychip")
                        .font(.system(size: 10.5))
                        .foregroundStyle(InspectorTheme.textSecondary)
                        .frame(width: 20, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("在下方内存面板查看 \(formatHex(ptr))")
            }
        }
        .padding(.leading, reg.changed ? 8 : 10)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .overlay(alignment: .leading) {
            if reg.changed {
                Rectangle()
                    .fill(InspectorTheme.callAmber)
                    .frame(width: 2)
                    .padding(.vertical, 2)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(reg.changed ? InspectorTheme.callAmber.opacity(0.08) : Color.clear)
        )
        .hoverRowHighlight(cornerRadius: 4)
        .contentShape(Rectangle())
        .onTapGesture {
            if looksLikePtr, let ptr = displayVal {
                model.jumpToAddressInMem(ptr)
            }
        }
        .contextMenu {
            if let ptr = displayVal, ptr != 0 {
                Button("查看内存 \(formatHex(ptr))") {
                    model.jumpToAddressInMem(ptr)
                }
                Divider()
            }
            Button("反编译 \(reg.name)") {
                model.runDecompile(regName: reg.name, anchorIdx: idx)
            }
            Button("反向污点 \(reg.name)") {
                model.runTaint(mode: "backward", regName: reg.name, anchorIdx: idx)
            }
            Button("前向污点 \(reg.name)") {
                model.runTaint(mode: "forward", regName: reg.name, anchorIdx: idx)
            }
            Divider()
            if let v = displayVal {
                Button("复制值") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(formatHex(v), forType: .string)
                    model.showStatus("已复制 \(reg.name) = \(formatHex(v))")
                }
            }
        }
    }
}

// MARK: - 2. Isolated Responsive Memory Hex Panel (Auto 8B / 16B Columns)

private struct MemoryHexPanelView: View {
    @Bindable var model: TraceDocumentModel

    var body: some View {
        GeometryReader { geo in
            let wideHex = geo.size.width >= 455
            let bytesPerRow = wideHex ? 16 : 8
            let compactBar = geo.size.width < 365

            VStack(spacing: 0) {
                InspectorHairline()
                HStack(spacing: 6) {
                    Text("内存")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(InspectorTheme.textSecondary)

                    TextField("0x地址", text: $model.memAddrText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(InspectorTheme.textPrimary)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(InspectorTheme.canvasBg)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                                )
                        )
                        .onSubmit {
                            model.selectedMemByteRange = nil
                            model.refreshMemSnapshot()
                        }

                    Menu {
                        ForEach([64, 128, 256, 512], id: \.self) { len in
                            Button {
                                if model.memLen != len {
                                    model.memLen = len
                                    model.selectedMemByteRange = nil
                                    model.refreshMemSnapshot()
                                }
                            } label: {
                                if model.memLen == len {
                                    Label("\(len)B", systemImage: "checkmark")
                                } else {
                                    Text("\(len)B")
                                }
                            }
                        }
                    } label: {
                        InspectorMenuChipLabel(
                            title: "\(model.memLen)B",
                            symbol: "chevron.up.chevron.down",
                            height: 22,
                            horizontalPadding: 7,
                            monospaced: true
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    Button("读取") {
                        model.selectedMemByteRange = nil
                        model.refreshMemSnapshot()
                    }
                    .buttonStyle(InspectorChipButtonStyle(tone: .accent, height: 22, horizontalPadding: 9))
                    .fixedSize()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(InspectorTheme.panelHeaderBg)

                if let snap = model.memSnapshot {
                    memActionBar(snap: snap, compact: compactBar)
                    InspectorHairline()

                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 2.5) {
                            ForEach(Array(stride(from: 0, to: snap.bytes.count, by: bytesPerRow)), id: \.self) { rowOff in
                                hexRow(snap: snap, rowOffset: rowOff, bytesPerRow: bytesPerRow)
                            }
                        }
                        .padding(8)
                    }
                    .background(InspectorTheme.canvasBg)
                } else {
                    InspectorHairline()
                    VStack(spacing: 3) {
                        Text("无内存快照")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(InspectorTheme.textSecondary)
                        Text("点击上方寄存器指针或输入地址")
                            .font(.system(size: 10.5))
                            .foregroundStyle(InspectorTheme.textMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(InspectorTheme.canvasBg)
                }
            }
        }
    }

    private func memActionBar(snap: MemSnapshot, compact: Bool) -> some View {
        let selRange = model.selectedMemByteRange
        let selAddr = selRange.map { snap.addr &+ UInt64($0.lowerBound) } ?? snap.addr
        let selLen = selRange.map { $0.count } ?? min(snap.len, 16)

        return HStack(spacing: 5) {
            if let r = selRange {
                Text("\(formatHex(selAddr)) (\(r.count)B)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(InspectorTheme.accentBlue)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("\(snap.known)/\(snap.len)B · #\(snap.idx)")
                    .font(.system(size: 10, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(InspectorTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)

            Button("反编译") {
                model.runDecompile(memAddr: selAddr, len: selLen, anchorIdx: snap.idx)
            }
            .buttonStyle(InspectorChipButtonStyle(tone: .neutral, height: 20, horizontalPadding: 8))
            .fixedSize()

            if compact {
                Menu {
                    Button("反向污点 (\(selLen)B)") {
                        model.runTaint(mode: "backward", memAddr: selAddr, len: selLen, anchorIdx: snap.idx)
                    }
                    Button("前向污点 (\(selLen)B)") {
                        model.runTaint(mode: "forward", memAddr: selAddr, len: selLen, anchorIdx: snap.idx)
                    }
                } label: {
                    InspectorMenuChipLabel(title: "污点", symbol: "chevron.down", height: 20, horizontalPadding: 8)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            } else {
                Button("反向污点") {
                    model.runTaint(mode: "backward", memAddr: selAddr, len: selLen, anchorIdx: snap.idx)
                }
                .buttonStyle(InspectorChipButtonStyle(tone: .neutral, height: 20, horizontalPadding: 8))
                .fixedSize()

                Button("前向污点") {
                    model.runTaint(mode: "forward", memAddr: selAddr, len: selLen, anchorIdx: snap.idx)
                }
                .buttonStyle(InspectorChipButtonStyle(tone: .neutral, height: 20, horizontalPadding: 8))
                .fixedSize()
            }

            if selRange != nil {
                Button {
                    model.selectedMemByteRange = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(InspectorTheme.textMuted)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(InspectorTheme.canvasBg.opacity(0.45))
    }

    private func hexRow(snap: MemSnapshot, rowOffset: Int, bytesPerRow: Int) -> some View {
        let count = min(bytesPerRow, snap.bytes.count - rowOffset)
        return HStack(spacing: 0) {
            Text(bytesPerRow == 16 ? formatHex(snap.addr &+ UInt64(rowOffset)) : String(format: "+%04x", rowOffset))
                .font(.system(size: 10.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(InspectorTheme.textMuted)
                .frame(width: bytesPerRow == 16 ? 88 : 42, alignment: .leading)

            HStack(spacing: bytesPerRow == 16 ? 2.0 : 3.5) {
                ForEach(0..<bytesPerRow, id: \.self) { col in
                    if bytesPerRow == 16 && col == 8 {
                        Spacer().frame(width: 4)
                    } else if bytesPerRow == 8 && col == 4 {
                        Spacer().frame(width: 4)
                    }
                    if col < count {
                        let byteIdx = rowOffset + col
                        let b = snap.bytes[byteIdx]
                        let isSelected = model.selectedMemByteRange?.contains(byteIdx) ?? false
                        Text(b.map { String(format: "%02x", $0) } ?? "??")
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular, design: .monospaced))
                            .foregroundStyle(
                                isSelected
                                    ? Color.white
                                    : (b == nil ? InspectorTheme.textMuted.opacity(0.68) : (b == 0 ? InspectorTheme.textSecondary : InspectorTheme.textPrimary))
                            )
                            .padding(.horizontal, 1)
                            .padding(.vertical, 0.5)
                            .background(
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(isSelected ? InspectorTheme.accentBlue : Color.clear)
                            )
                            .onTapGesture {
                                handleByteTap(byteIdx: byteIdx)
                            }
                            .help("点选起始字节，Shift+点击可扩展选区")
                    } else {
                        Text("  ")
                            .font(.system(size: 10.5, design: .monospaced))
                            .padding(.horizontal, 1)
                    }
                }
            }

            Spacer().frame(width: 8)

            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { col in
                    let byteIdx = rowOffset + col
                    let b = snap.bytes[byteIdx]
                    let isSelected = model.selectedMemByteRange?.contains(byteIdx) ?? false
                    let ch: String = {
                        guard let v = b else { return "·" }
                        return (0x20...0x7e).contains(v) ? String(UnicodeScalar(v)) : "."
                    }()
                    Text(ch)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(
                            isSelected
                                ? InspectorTheme.regIce
                                : (b == nil ? InspectorTheme.textMuted.opacity(0.6) : InspectorTheme.immMint.opacity(0.88))
                        )
                        .background(isSelected ? InspectorTheme.accentBlue.opacity(0.32) : Color.clear)
                        .onTapGesture {
                            handleByteTap(byteIdx: byteIdx)
                        }
                }
            }
        }
    }

    private func handleByteTap(byteIdx: Int) {
        let shiftDown = NSEvent.modifierFlags.contains(.shift)
        if shiftDown, let existing = model.selectedMemByteRange {
            let lo = min(existing.lowerBound, byteIdx)
            let hi = max(existing.upperBound, byteIdx)
            model.selectedMemByteRange = lo...hi
        } else {
            model.selectedMemByteRange = byteIdx...byteIdx
        }
    }
}

// MARK: - 3. Isolated Decompile Panel (Cached Pseudo-C Syntax Highlighting + Badge Pop)

private struct DecompilePanelView: View {
    @Bindable var model: TraceDocumentModel
    @State private var cachedSourceCode: String = ""
    @State private var cachedHighlighted: AttributedString = AttributedString("")

    private static let cKeywordRegex = try? NSRegularExpression(
        pattern: #"\b(uint8_t|uint16_t|uint32_t|uint64_t|int8_t|int16_t|int32_t|int64_t|size_t|void|const|static|return|if|else|for|while)\b"#,
        options: [.anchorsMatchLines]
    )
    private static let cNumberRegex = try? NSRegularExpression(
        pattern: #"\b(0x[0-9a-fA-F]+[uUlL]*|\d+[uUlL]*)\b"#,
        options: [.anchorsMatchLines]
    )
    private static let cCallRegex = try? NSRegularExpression(
        pattern: #"\b[a-zA-Z_][a-zA-Z0-9_]*(?=\s*\()"#,
        options: [.anchorsMatchLines]
    )
    private static let cCommentRegex = try? NSRegularExpression(
        pattern: #"//.*$"#,
        options: [.anchorsMatchLines]
    )

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Toggle("--fold-rodata", isOn: $model.decompileFoldRodata)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(model.hasAttachedElf ? InspectorTheme.passEmerald : InspectorTheme.textSecondary)
                    .help(model.hasAttachedElf ? "已挂载 ELF，开启 .rodata 常量折叠" : "挂载 .so 后可折叠 .rodata 查找表")

                Toggle("--from-start", isOn: $model.decompileFromStart)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(InspectorTheme.textSecondary)
                    .help("从 #0 追溯，不限于当前函数边界")

                Spacer()

                if model.lastDecompileSeed != nil {
                    Button("重跑") {
                        model.rerunLastDecompile()
                    }
                    .buttonStyle(InspectorChipButtonStyle(tone: .neutral, height: 20, horizontalPadding: 8))
                    .fixedSize()
                    .disabled(model.isRunningDecompile)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(InspectorTheme.canvasBg.opacity(0.45))

            InspectorHairline()

            if model.isRunningDecompile {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("反编译中…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(InspectorTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let rep = model.decompileReport {
                decompileResultView(rep)
            } else {
                VStack(spacing: 4) {
                    Text("无反编译结果")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(InspectorTheme.textSecondary)
                    Text("右键寄存器、内存或指令以反编译")
                        .font(.system(size: 11))
                        .foregroundStyle(InspectorTheme.textMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            updateHighlightIfNeeded(model.decompileReport?.cCode)
        }
        .onChange(of: model.decompileReport?.cCode) { _, newCode in
            updateHighlightIfNeeded(newCode)
        }
    }

    private func updateHighlightIfNeeded(_ raw: String?) {
        let code = raw ?? "// (empty slice)"
        if code != cachedSourceCode {
            cachedSourceCode = code
            cachedHighlighted = Self.highlightPseudoC(code)
        }
    }

    private func decompileResultView(_ rep: DecompileReportDTO) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if let verified = rep.verified {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(verified ? InspectorTheme.passEmerald : InspectorTheme.taintMagenta)
                                .frame(width: 6, height: 6)
                            Text(verified ? "PASS" : "MISMATCH")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(verified ? InspectorTheme.passEmerald : InspectorTheme.taintMagenta)
                        }
                        .id("\(verified)-\(rep.anchorIdx ?? 0)")
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                        .animation(MotionCurve.badgePop, value: rep.verified)

                        Text("·").foregroundStyle(InspectorTheme.textMuted)
                    }

                    Text("\(rep.rawNodes ?? 0) → \(rep.simplifiedNodes ?? 0) nodes")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(InspectorTheme.textSecondary)
                        .contentTransition(.numericText())
                        .animation(MotionCurve.numericTick, value: rep.simplifiedNodes)

                    if let slice = rep.sliceInsns {
                        Text("·").foregroundStyle(InspectorTheme.textMuted)
                        Text("\(slice) insns")
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(InspectorTheme.textMuted)
                    }

                    Spacer()

                    if let code = rep.cCode, !code.isEmpty {
                        Button("复制 C") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(code, forType: .string)
                            model.showStatus("已复制伪 C")
                        }
                        .buttonStyle(InspectorChipButtonStyle(tone: .neutral, height: 20, horizontalPadding: 8))
                        .fixedSize()
                    }
                }

                if let seed = rep.seedDesc {
                    Text("\(seed)  (#\(rep.stopIdx ?? 0)..#\(rep.anchorIdx ?? 0))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(InspectorTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let expHex = rep.expectedOutputBytesHex {
                    Text("Out: \(expHex)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(InspectorTheme.immMint)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if let exp = rep.expectedOutput {
                    Text("Out: \(formatHex(exp))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(InspectorTheme.immMint)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(InspectorTheme.panelHeaderBg)

            if let origins = rep.originAnnotations, !origins.isEmpty {
                InspectorHairline()
                DisclosureGroup("输入源 (\(origins.count))") {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(origins, id: \.self) { line in
                            Text(line)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(InspectorTheme.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(InspectorTheme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(InspectorTheme.canvasBg.opacity(0.4))
            }

            InspectorHairline()

            if let err = rep.error {
                Text("错误: \(err)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(InspectorTheme.taintMagenta)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(InspectorTheme.canvasBg)
            } else {
                ScrollView([.vertical, .horizontal]) {
                    Text(cachedHighlighted)
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineSpacing(3.5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .background(InspectorTheme.canvasBg)
            }
        }
    }

    private static func highlightPseudoC(_ code: String) -> AttributedString {
        var attr = AttributedString(code)
        attr.foregroundColor = InspectorTheme.textPrimary

        let ns = code as NSString
        let full = NSRange(location: 0, length: ns.length)

        func paint(regex: NSRegularExpression?, color: Color) {
            guard let regex else { return }
            for m in regex.matches(in: code, range: full) {
                if let range = Range(m.range, in: code),
                   let aRange = Range(range, in: attr) {
                    attr[aRange].foregroundColor = color
                }
            }
        }

        paint(regex: cKeywordRegex, color: InspectorTheme.callAmber)
        paint(regex: cNumberRegex, color: InspectorTheme.immMint)
        paint(regex: cCallRegex, color: InspectorTheme.regIce)
        paint(regex: cCommentRegex, color: InspectorTheme.textMuted)
        return attr
    }
}
