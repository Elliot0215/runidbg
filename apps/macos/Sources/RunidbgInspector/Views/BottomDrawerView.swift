import SwiftUI

/// 底部统一停靠栏：全宽时间轴（支持拖拽调高 / 32pt 迷你事件条）、污点链、搜索
struct BottomDrawerView: View {
    @Bindable var model: TraceDocumentModel
    @Namespace private var dockTabNS

    var body: some View {
        VStack(spacing: 0) {
            dockHeader
            InspectorHairline()

            switch model.bottomDockTab {
            case .timeline:
                FlamegraphTimelineView(model: model, miniMode: model.timelineMiniMode)
                    .frame(height: model.timelineMiniMode ? 32 : nil)
                    .frame(maxWidth: .infinity, maxHeight: model.timelineMiniMode ? 32 : .infinity)
            case .taint:
                TaintDockPanelView(model: model)
            case .search:
                SearchDockPanelView(model: model)
            }
        }
        .background(InspectorTheme.elevatedBg)
    }

    private var dockHeader: some View {
        HStack(spacing: 8) {
            // Unified bottom dock tabs
            HStack(spacing: 2) {
                ForEach(BottomDockTab.allCases) { tab in
                    let active = model.bottomDockTab == tab
                    Button {
                        withAnimation(MotionCurve.tabGlide) {
                            model.bottomDockTab = tab
                            if tab != .timeline && model.timelineMiniMode {
                                model.timelineMiniMode = false
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                            Text(tabTitle(tab))
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .monospacedDigit()
                        }
                        .foregroundStyle(active ? InspectorTheme.textPrimary : InspectorTheme.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.white.opacity(0.10))
                                    .matchedGeometryEffect(id: "dockActivePill", in: dockTabNS)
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
            .layoutPriority(1)

            // Contextual middle/right controls for Timeline
            if model.bottomDockTab == .timeline {
                // 独立子视图隔离 120Hz hover 刷新，不触发整个 BottomDrawerView 重绘
                TimelineHoverReadoutView(model: model)
                    .layoutPriority(0)

                Spacer(minLength: 6)

                HStack(spacing: 8) {
                    legendDot(InspectorTheme.jniGold, "JNI")
                    legendDot(InspectorTheme.hleSteel, "HLE")
                    if !model.taintedIndices.isEmpty {
                        HStack(spacing: 4) {
                            Circle().fill(InspectorTheme.taintMagenta).frame(width: 6, height: 6)
                            Text("污点 \(model.taintedIndices.count)")
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                        .foregroundStyle(InspectorTheme.taintMagenta)
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(InspectorTheme.textSecondary)
                .layoutPriority(1)

                InspectorHairline(axis: .vertical).frame(height: 11)

                // Zoom controls (animated smoothly at 120Hz via Animatable viewport)
                HStack(spacing: 4) {
                    Button {
                        withAnimation(MotionCurve.zoomSpring) {
                            model.setTimelineZoom(model.timelineZoom / 2.0)
                        }
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                            .font(.system(size: 11))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.timelineZoom <= 1.0)

                    Text(String(format: "%.0fx", model.timelineZoom))
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(InspectorTheme.textSecondary)
                        .frame(width: 28)
                        .contentTransition(.numericText())
                        .animation(MotionCurve.numericTick, value: model.timelineZoom)

                    Button {
                        withAnimation(MotionCurve.zoomSpring) {
                            model.setTimelineZoom(model.timelineZoom * 2.0)
                        }
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                            .font(.system(size: 11))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.timelineZoom >= 256.0)

                    if model.timelineZoom > 1.0 {
                        Button("重置") {
                            withAnimation(MotionCurve.zoomSpring) {
                                model.resetTimelineZoom()
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 10.5))
                        .foregroundStyle(InspectorTheme.accentBlue)
                    }
                }
                .layoutPriority(1)

                InspectorHairline(axis: .vertical).frame(height: 11)

                // 32pt Mini Mode toggle
                Button {
                    withAnimation(MotionCurve.panelSlide) {
                        model.timelineMiniMode.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.timelineMiniMode ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                            .font(.system(size: 10.5))
                        Text(model.timelineMiniMode ? "展开" : "迷你轨")
                            .font(.system(size: 10.5))
                    }
                    .foregroundStyle(model.timelineMiniMode ? InspectorTheme.accentBlue : InspectorTheme.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .contentShape(Rectangle())
                    .hoverRowHighlight(cornerRadius: 4)
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .help(model.timelineMiniMode ? "展开完整火焰图 (⌥⌘1)" : "切为迷你时间轴 (⌥⌘1)")
            } else {
                Spacer()

                if model.bottomDockTab == .taint, model.taintReport != nil {
                    Button("清除高亮") {
                        model.clearTaint()
                    }
                    .buttonStyle(InspectorChipButtonStyle(tone: .neutral, height: 20, horizontalPadding: 8))
                    .fixedSize()
                }
            }

            Button {
                withAnimation(MotionCurve.panelSlide) {
                    model.showBottomDock = false
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(InspectorTheme.textSecondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .hoverRowHighlight(cornerRadius: 4)
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .help("隐藏底栏 (⌥⌘2)")
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(InspectorTheme.panelHeaderBg)
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
        }
    }

    private func tabTitle(_ tab: BottomDockTab) -> String {
        switch tab {
        case .timeline:
            return "时间轴"
        case .taint:
            if let count = model.taintReport?.steps?.count {
                return "污点链 (\(count))"
            }
            return "污点链"
        case .search:
            if let count = model.searchReport?.hits.count {
                return "搜索 (\(count))"
            }
            return "搜索"
        }
    }
}

// MARK: - Isolated 120Hz Timeline Hover Readout

private struct TimelineHoverReadoutView: View {
    @Bindable var model: TraceDocumentModel

    var body: some View {
        if let hovered = model.timelineHoveredNode {
            HStack(spacing: 6) {
                Circle()
                    .fill(InspectorTheme.flameColor(for: hovered.targetPc, depth: hovered.depth))
                    .frame(width: 6, height: 6)
                Text(hovered.loc)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(InspectorTheme.textPrimary)
                    .truncationMode(.middle)
                Text(String(format: "%d insns (%.1f%%)", hovered.insns, hovered.pct))
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(InspectorTheme.textSecondary)
                    .fixedSize()
                Text("#\(hovered.startIdx)..#\(hovered.endIdx)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(InspectorTheme.textMuted)
                    .fixedSize()
            }
            .lineLimit(1)
        } else if let idx = model.timelineHoveredIdx {
            Text("#\(idx)")
                .font(.system(size: 10.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(InspectorTheme.textMuted)
                .lineLimit(1)
        }
    }
}

// MARK: - Isolated Taint Tab

private struct TaintDockPanelView: View {
    @Bindable var model: TraceDocumentModel

    var body: some View {
        VStack(spacing: 0) {
            if model.isRunningTaint {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("污点追踪中…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(InspectorTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let rep = model.taintReport {
                HStack(spacing: 8) {
                    Text((rep.mode ?? "taint").uppercased())
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(InspectorTheme.taintMagenta)

                    if let seed = rep.seedDesc {
                        Text(seed)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(InspectorTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Text("扫描 \(rep.scannedInsns ?? 0) · 命中 \(rep.steps?.count ?? 0) 步")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(InspectorTheme.textSecondary)
                        .fixedSize()

                    Spacer()

                    if let mems = rep.taintedMemRanges, !mems.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(mems.prefix(3)) { m in
                                Button("\(formatHex(m.addr))[\(m.len)B]") {
                                    model.jumpToAddressInMem(m.addr, len: max(64, m.len))
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(InspectorTheme.memWriteCyan)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(InspectorTheme.canvasBg.opacity(0.45))

                if let origins = rep.originAnnotations, !origins.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("输入源:")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(InspectorTheme.callAmber)
                            ForEach(origins, id: \.self) { o in
                                Text(o)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(InspectorTheme.textSecondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                    }
                }

                InspectorHairline()

                if let steps = rep.steps, !steps.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(steps) { step in
                                taintStepRow(step)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 3)
                    }
                    .background(InspectorTheme.canvasBg)
                } else {
                    Text(rep.error ?? "无传播步骤")
                        .font(.system(size: 11.5))
                        .foregroundStyle(InspectorTheme.textMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Text("右键指令、寄存器或内存发起污点追踪")
                    .font(.system(size: 11.5))
                    .foregroundStyle(InspectorTheme.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func taintStepRow(_ step: TaintStepItem) -> some View {
        let isSelected = model.selectedIdx == step.idx
        return HStack(spacing: 8) {
            Text("#\(step.idx)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(InspectorTheme.taintMagenta)
                .frame(width: 68, alignment: .trailing)

            Text(step.kind)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(InspectorTheme.textSecondary)
                .frame(width: 50, alignment: .center)

            Text(step.loc)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(InspectorTheme.textSecondary)
                .frame(width: 145, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)

            Text(step.asm)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(InspectorTheme.textPrimary)
                .frame(minWidth: 180, alignment: .leading)
                .lineLimit(1)

            Spacer(minLength: 6)

            let flow = "\(step.sources.joined(separator: ",")) → \(step.dests.joined(separator: ","))"
            Text(flow)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(InspectorTheme.immMint)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isSelected ? InspectorTheme.selectionBg : Color.clear)
        )
        .hoverRowHighlight(cornerRadius: 4)
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectRow(step.idx, requestScroll: true)
        }
    }
}

// MARK: - Isolated Search Tab (Auto-Focus on ⌘F)

private struct SearchDockPanelView: View {
    @Bindable var model: TraceDocumentModel
    @FocusState private var searchInputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Menu {
                    ForEach([
                        ("ascii", "ASCII"),
                        ("bytes", "Hex 字节"),
                        ("addr", "内存地址"),
                        ("val", "寄存器值"),
                        ("pc", "PC 地址"),
                    ], id: \.0) { tag, title in
                        Button {
                            model.searchKind = tag
                        } label: {
                            if model.searchKind == tag {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                    }
                } label: {
                    InspectorMenuChipLabel(
                        title: searchKindTitle,
                        symbol: "chevron.up.chevron.down",
                        height: 24,
                        horizontalPadding: 8
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                TextField(searchPlaceholder, text: $model.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(InspectorTheme.textPrimary)
                    .focused($searchInputFocused)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(InspectorTheme.canvasBg)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                            )
                    )
                    .onSubmit {
                        model.executeSearch()
                    }

                Button("搜索") {
                    model.executeSearch()
                }
                .buttonStyle(InspectorChipButtonStyle(tone: .accent, height: 24, horizontalPadding: 10))
                .fixedSize()
                .disabled(model.isSearching || model.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty)

                if model.isSearching {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(InspectorTheme.canvasBg.opacity(0.45))

            InspectorHairline()

            if let rep = model.searchReport {
                if rep.hits.isEmpty {
                    Text("无匹配结果")
                        .font(.system(size: 11.5))
                        .foregroundStyle(InspectorTheme.textMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(rep.hits) { hit in
                                searchHitRow(hit)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 3)
                    }
                    .background(InspectorTheme.canvasBg)
                }
            } else {
                Text("输入关键词按 Enter 搜索")
                    .font(.system(size: 11.5))
                    .foregroundStyle(InspectorTheme.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            if model.searchFocusToken > 0 {
                DispatchQueue.main.async {
                    searchInputFocused = true
                }
            }
        }
        .onChange(of: model.searchFocusToken) { _, _ in
            DispatchQueue.main.async {
                searchInputFocused = true
            }
        }
    }

    private var searchKindTitle: String {
        switch model.searchKind {
        case "ascii": return "ASCII"
        case "bytes": return "Hex 字节"
        case "addr": return "内存地址"
        case "val": return "寄存器值"
        case "pc": return "PC 地址"
        default: return "ASCII"
        }
    }

    private var searchPlaceholder: String {
        switch model.searchKind {
        case "ascii": return "JNI_OnLoad / com/example"
        case "bytes": return "50 4b 03 04"
        case "addr": return "0x74e6c01000"
        case "val": return "0x12345678"
        case "pc": return "0x74e6b12340"
        default: return "搜索…"
        }
    }

    private func searchHitRow(_ hit: SearchHitItem) -> some View {
        let isSelected = model.selectedIdx == hit.idx
        return HStack(spacing: 8) {
            Text("#\(hit.idx)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(InspectorTheme.accentBlue)
                .frame(width: 68, alignment: .trailing)

            Text(hit.kind)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(hit.kind.contains("write") ? InspectorTheme.memWriteCyan : InspectorTheme.accentIndigo)
                .frame(width: 60, alignment: .center)

            Text(hit.loc)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(InspectorTheme.textSecondary)
                .frame(width: 150, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)

            if let addr = hit.addr, addr != 0 {
                Button(formatHex(addr)) {
                    model.selectRow(hit.idx, requestScroll: true)
                    model.jumpToAddressInMem(addr)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(InspectorTheme.memWriteCyan)
            }

            Text(hit.summary)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(InspectorTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isSelected ? InspectorTheme.selectionBg : Color.clear)
        )
        .hoverRowHighlight(cornerRadius: 4)
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectRow(hit.idx, requestScroll: true)
        }
    }
}
