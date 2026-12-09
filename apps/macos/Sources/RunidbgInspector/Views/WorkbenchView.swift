import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 单窗口主工作台：顶部完全由原生 macOS Unified NSToolbar 承载；主体为持久化三栏代码工作区 + 底部全宽可拖拽时间轴停靠栏 + 22pt 独立状态栏
struct WorkbenchView: View {
    @Bindable var model: TraceDocumentModel
    @State private var isDropTargeted = false
    @State private var bottomDockHeight: CGFloat = 176

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if model.isLoading {
                    loadingView
                } else if let err = model.loadError {
                    errorView(err)
                } else {
                    workbenchBody
                }

                InspectorHairline()
                BottomStatusBarView(model: model)
            }
            .background(InspectorTheme.canvasBg)

            if isDropTargeted {
                dropOverlay
                    .transition(.opacity)
            }

            if model.showCommandPalette {
                CommandPaletteView(model: model)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .animation(model.showCommandPalette ? MotionCurve.modalPop : MotionCurve.modalDismiss, value: model.showCommandPalette)
        .animation(MotionCurve.microHover, value: isDropTargeted)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    // MARK: - Persistent Main Workspace (Zero NSTableView Teardown on Dock/Mini Toggle)

    private var workbenchBody: some View {
        VStack(spacing: 0) {
            upperThreePaneSplit
                .frame(maxWidth: .infinity, minHeight: 250, maxHeight: .infinity)

            if model.showBottomDock {
                if !model.timelineMiniMode {
                    BottomDockResizeDivider(dockHeight: $bottomDockHeight)
                } else {
                    InspectorHairline()
                }

                BottomDrawerView(model: model)
                    .frame(height: model.timelineMiniMode ? 61 : bottomDockHeight)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(MotionCurve.panelSlide, value: model.showBottomDock)
        .animation(MotionCurve.panelSlide, value: model.timelineMiniMode)
    }

    private var upperThreePaneSplit: some View {
        HSplitView {
            if model.showLeftSidebar {
                SidebarView(model: model)
                    .frame(minWidth: 215, idealWidth: 256, maxWidth: 380)
            }

            ZStack(alignment: .top) {
                DisassemblyTableView(
                    model: model,
                    totalInsns: model.totalInsns,
                    selectedIdx: model.selectedIdx,
                    scrollRequestToken: model.scrollRequestToken,
                    tableDataVersion: model.tableDataVersion,
                    tableOverlayVersion: model.tableOverlayVersion,
                    mcpArrivalRowIdx: model.mcpArrivalRowIdx,
                    mcpArrivalToken: model.mcpArrivalToken
                )

                MCPToastOverlayHost(model: model)
            }
            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)

            if model.showRightInspector {
                InspectorView(model: model)
                    .frame(minWidth: 320, idealWidth: 400, maxWidth: 580)
            }
        }
    }

    // MARK: - Loading / Error / Drop Overlay

    private var loadingView: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("正在打开 \(model.fileName)…")
                .font(.system(size: 12.5))
                .foregroundStyle(InspectorTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ err: String) -> some View {
        VStack(spacing: 10) {
            Text("无法打开 Trace 文件")
                .font(.headline)
                .foregroundStyle(InspectorTheme.textPrimary)
            Text(err)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(InspectorTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            Button("重试") {
                model.retryOpen()
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dropOverlay: some View {
        ZStack {
            Color.black.opacity(0.38).ignoresSafeArea()
            Text("打开 .rtrace 或挂载 .so")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(InspectorTheme.textPrimary)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(InspectorTheme.accentBlue, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        )
                }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !fileProviders.isEmpty else { return false }

        Task { @MainActor in
            var elfBatch: [(URL, UInt64)] = []
            for provider in fileProviders {
                let resolvedURL: URL? = await withCheckedContinuation { cont in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        if let data = item as? Data {
                            cont.resume(returning: URL(dataRepresentation: data, relativeTo: nil))
                        } else {
                            cont.resume(returning: item as? URL)
                        }
                    }
                }
                guard let fileURL = resolvedURL else { continue }
                let ext = fileURL.pathExtension.lowercased()
                if ext == "rtrace" || ext == "idx" {
                    TraceWindowManager.shared.openTrace(url: fileURL, activate: true)
                } else {
                    elfBatch.append((fileURL, 0))
                }
            }
            if !elfBatch.isEmpty {
                model.attachElfs(elfBatch)
            }
        }
        return true
    }
}

// MARK: - Custom Drag Handle for Bottom Dock (Zero Teardown + Smooth Spring Resize)

private struct BottomDockResizeDivider: View {
    @Binding var dockHeight: CGFloat
    @State private var isHovered = false
    @State private var cursorPushed = false
    @State private var dragStartHeight: CGFloat?

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isHovered || dragStartHeight != nil ? InspectorTheme.accentBlue.opacity(0.65) : InspectorTheme.hairline)
                .frame(height: isHovered || dragStartHeight != nil ? 1.5 : 0.5)
        }
        .frame(height: 5)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            if hovering && !cursorPushed {
                NSCursor.resizeUpDown.push()
                cursorPushed = true
            } else if !hovering && cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
        .onDisappear {
            if cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartHeight == nil {
                        dragStartHeight = dockHeight
                    }
                    let base = dragStartHeight ?? dockHeight
                    let proposed = base - value.translation.height
                    dockHeight = max(115, min(420, proposed))
                }
                .onEnded { _ in
                    dragStartHeight = nil
                }
        )
        .animation(MotionCurve.microHover, value: isHovered)
    }
}

// MARK: - Bold MCP "Ghost Pilot" Floating Capsule (Isolated Subview)

private struct MCPToastOverlayHost: View {
    @Bindable var model: TraceDocumentModel

    var body: some View {
        Group {
            if let toast = model.mcpToast {
                let accent: Color = switch toast.accentKind {
                case "magenta": InspectorTheme.taintMagenta
                case "green": InspectorTheme.passEmerald
                case "amber": InspectorTheme.callAmber
                default: InspectorTheme.accentBlue
                }

                HStack(spacing: 8) {
                    Circle()
                        .fill(accent)
                        .frame(width: 6.5, height: 6.5)

                    Text("MCP")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(accent)

                    Text(toast.tool)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(InspectorTheme.textPrimary)

                    InspectorHairline(axis: .vertical).frame(height: 11)

                    Text(toast.detail)
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(InspectorTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Capsule(style: .continuous)
                                .fill(InspectorTheme.elevatedBg.opacity(0.68))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(accent.opacity(0.38), lineWidth: 0.75)
                        )
                        .shadow(color: .black.opacity(0.38), radius: 14, y: 6)
                }
                .padding(.top, 36)
                .allowsHitTesting(false)
                .id(toast.id)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.90)),
                        removal: .move(edge: .top).combined(with: .opacity)
                    )
                )
            }
        }
        .animation(MotionCurve.toastSpring, value: model.mcpToast?.id)
    }
}

// MARK: - Isolated 22pt Bottom Status Bar (Prevents WorkbenchView Body Invalidations)

private struct BottomStatusBarView: View {
    @Bindable var model: TraceDocumentModel
    private let mcpLive = MCPLiveCenter.shared

    var body: some View {
        HStack(spacing: 10) {
            if let regs = model.regsSnapshot {
                HStack(spacing: 6) {
                    Text("#\(regs.idx)")
                        .contentTransition(.numericText())
                    Text(formatHex(regs.pc))
                    Text(regs.loc)
                        .truncationMode(.middle)
                }
                .font(.system(size: 10.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(InspectorTheme.textSecondary)
                .lineLimit(1)
                .animation(MotionCurve.numericTick, value: regs.idx)
            } else if model.totalInsns > 0 {
                Text("#\(model.selectedIdx)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(InspectorTheme.textMuted)
                    .contentTransition(.numericText())
            }

            Spacer(minLength: 8)

            if let msg = model.statusMessage {
                Text(msg)
                    .font(.system(size: 10.5))
                    .foregroundStyle(InspectorTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if let tool = mcpLive.activeToolName {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("MCP: \(tool)…")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(InspectorTheme.textSecondary)
                }
            }

            if let info = model.info {
                if !info.attachedElfs.isEmpty {
                    InspectorHairline(axis: .vertical).frame(height: 11)
                    Text(info.attachedElfs.count == 1 ? info.attachedElfs[0].name : "\(info.attachedElfs.count) ELFs")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(InspectorTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 120)
                }
                InspectorHairline(axis: .vertical).frame(height: 11)
                Text("\(info.totalInsns.formatted()) insns · \(info.level)\(info.hasExt ? " · \(info.extLen.formatted()) ext" : "")")
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(InspectorTheme.textMuted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 22)
        .background(InspectorTheme.panelHeaderBg)
        .animation(MotionCurve.microHover, value: model.statusMessage)
    }
}

// MARK: - Native macOS Unified NSToolbar SwiftUI Item Views

struct ToolbarLeadingClusterView: View {
    @Bindable var model: TraceDocumentModel

    var body: some View {
        HStack(spacing: 2) {
            Button {
                model.showLeftSidebar.toggle()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(model.showLeftSidebar ? InspectorTheme.accentBlue : InspectorTheme.textSecondary)
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
                    .hoverRowHighlight(cornerRadius: 5)
            }
            .buttonStyle(.plain)
            .help("显示/隐藏导航栏 (⌘0)")

            InspectorHairline(axis: .vertical).frame(height: 13).padding(.horizontal, 2)

            Button {
                model.goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(model.canGoBack ? InspectorTheme.textPrimary : InspectorTheme.textMuted.opacity(0.5))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .hoverRowHighlight(cornerRadius: 5)
            }
            .buttonStyle(.plain)
            .disabled(!model.canGoBack)
            .help("后退 (⌘[)")

            Button {
                model.goForward()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(model.canGoForward ? InspectorTheme.textPrimary : InspectorTheme.textMuted.opacity(0.5))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .hoverRowHighlight(cornerRadius: 5)
            }
            .buttonStyle(.plain)
            .disabled(!model.canGoForward)
            .help("前进 (⌘])")
        }
        .padding(.horizontal, 2)
    }
}

struct ToolbarElfClusterView: View {
    @Bindable var model: TraceDocumentModel
    @State private var showElfPopover = false

    var body: some View {
        HStack(spacing: 4) {
            if let elfs = model.info?.attachedElfs, let first = elfs.first {
                HStack(spacing: 3) {
                    Button {
                        showElfPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text(first.name)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(InspectorTheme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 116)
                            if elfs.count > 1 {
                                Text("+\(elfs.count - 1)")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(InspectorTheme.accentBlue)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showElfPopover, arrowEdge: .bottom) {
                        elfManagerPopover(elfs: elfs)
                    }

                    Button {
                        model.clearElfs()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(InspectorTheme.textMuted)
                            .frame(width: 14, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("卸载全部 ELF")
                }
                .padding(.leading, 7)
                .padding(.trailing, 4)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                        )
                )
            }

            Button {
                pickElfFile()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .medium))
                    Text(model.hasAttachedElf ? "ELF" : "挂载 ELF")
                        .font(.system(size: 11))
                }
                .foregroundStyle(InspectorTheme.textSecondary)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .contentShape(Rectangle())
                .hoverRowHighlight(cornerRadius: 5)
            }
            .buttonStyle(.plain)
            .help("挂载 ELF (.so) 以解析符号与 .rodata")
        }
    }

    private func elfManagerPopover(elfs: [AttachedElfItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("已挂载 ELF (\(elfs.count))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(InspectorTheme.textPrimary)
                Spacer()
                Button("+ 挂载…") {
                    showElfPopover = false
                    pickElfFile()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(InspectorTheme.accentBlue)
            }
            .padding(10)

            InspectorHairline()

            VStack(alignment: .leading, spacing: 4) {
                ForEach(elfs) { elf in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(elf.name)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(InspectorTheme.textPrimary)
                            Spacer()
                            if let base = elf.baseOverride {
                                Text(formatHex(base))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(InspectorTheme.accentBlue)
                            }
                        }
                        Text(elf.path)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(InspectorTheme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .padding(8)

            InspectorHairline()

            HStack {
                Spacer()
                Button("卸载全部 ELF") {
                    showElfPopover = false
                    model.clearElfs()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(InspectorTheme.taintMagenta)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .frame(width: 300)
        .background(InspectorTheme.elevatedBg)
    }

    private func pickElfFile() {
        let panel = NSOpenPanel()
        panel.title = "选择 ARM64 ELF (.so)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            model.attachElfs(panel.urls.map { ($0, 0) })
        }
    }
}

struct ToolbarTrailingClusterView: View {
    @Bindable var model: TraceDocumentModel
    @State private var showMCPPopover = false
    private let mcpLive = MCPLiveCenter.shared

    var body: some View {
        HStack(spacing: 6) {
            // MCP indicator + follow toggle
            HStack(spacing: 2) {
                Button {
                    showMCPPopover.toggle()
                } label: {
                    HStack(spacing: 5) {
                        if mcpLive.activeToolName != nil {
                            ProgressView().controlSize(.mini)
                        } else {
                            Circle()
                                .fill(mcpLive.isListening ? InspectorTheme.passEmerald : InspectorTheme.textMuted)
                                .frame(width: 6, height: 6)
                        }
                        Text(mcpLive.activeToolName ?? "MCP")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(mcpLive.activeToolName != nil ? InspectorTheme.textPrimary : InspectorTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 112, alignment: .leading)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                    .hoverRowHighlight(cornerRadius: 5)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showMCPPopover, arrowEdge: .bottom) {
                    mcpPopover
                }
                .help("MCP 活动 (\(mcpLive.socketPath))")

                Button {
                    mcpLive.followMCP.toggle()
                    model.showStatus(mcpLive.followMCP ? "MCP 同步：开" : "MCP 同步：暂停")
                } label: {
                    Image(systemName: mcpLive.followMCP ? "link" : "pause")
                        .font(.system(size: 10.5))
                        .foregroundStyle(mcpLive.followMCP ? InspectorTheme.textSecondary : InspectorTheme.textMuted)
                        .frame(width: 22, height: 24)
                        .contentShape(Rectangle())
                        .hoverRowHighlight(cornerRadius: 5)
                }
                .buttonStyle(.plain)
                .help(mcpLive.followMCP ? "跟随 MCP：开 (⌘⇧M)" : "跟随 MCP：暂停 (⌘⇧M)")
            }

            // Quick jump ⌘K
            Button {
                model.showCommandPalette.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5))
                        .foregroundStyle(InspectorTheme.textMuted)
                    Text("跳转")
                        .font(.system(size: 11))
                        .foregroundStyle(InspectorTheme.textSecondary)
                    Spacer()
                    Text("⌘K")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(InspectorTheme.textMuted)
                }
                .padding(.horizontal, 8)
                .frame(width: 102, height: 23)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                        )
                )
            }
            .buttonStyle(.plain)

            // Copy Context
            Button {
                model.copyContextMarkdown()
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 12))
                    .foregroundStyle(InspectorTheme.textSecondary)
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
                    .hoverRowHighlight(cornerRadius: 5)
            }
            .buttonStyle(.plain)
            .help("复制上下文为 Markdown (⌘⇧C)")

            InspectorHairline(axis: .vertical).frame(height: 13)

            // Bottom Dock & Right Inspector toggles
            Button {
                withAnimation(MotionCurve.panelSlide) {
                    model.showBottomDock.toggle()
                }
            } label: {
                Image(systemName: "rectangle.bottomhalf.inset.filled")
                    .font(.system(size: 12.5))
                    .foregroundStyle(model.showBottomDock ? InspectorTheme.accentBlue : InspectorTheme.textSecondary)
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
                    .hoverRowHighlight(cornerRadius: 5)
            }
            .buttonStyle(.plain)
            .help("显示/隐藏底部时间轴与抽屉 (⌥⌘2)")

            Button {
                model.showRightInspector.toggle()
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 13))
                    .foregroundStyle(model.showRightInspector ? InspectorTheme.accentBlue : InspectorTheme.textSecondary)
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
                    .hoverRowHighlight(cornerRadius: 5)
            }
            .buttonStyle(.plain)
            .help("显示/隐藏右侧检查器 (⌥⌘0)")
        }
    }

    private var mcpPopover: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("MCP 活动")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(InspectorTheme.textPrimary)
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(mcpLive.isListening ? InspectorTheme.passEmerald : InspectorTheme.textMuted)
                        .frame(width: 6, height: 6)
                    Text(mcpLive.isListening ? "监听中" : "未连接")
                        .font(.system(size: 10.5))
                        .foregroundStyle(InspectorTheme.textSecondary)
                }
            }
            .padding(10)

            InspectorHairline()

            if mcpLive.recentEvents.isEmpty {
                VStack(spacing: 5) {
                    Text("暂无事件")
                        .font(.system(size: 12))
                        .foregroundStyle(InspectorTheme.textSecondary)
                    if !mcpLive.socketPath.isEmpty {
                        Text(mcpLive.socketPath)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(InspectorTheme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(mcpLive.recentEvents) { entry in
                            Button {
                                if let idx = entry.focusIdx {
                                    model.selectRow(idx, requestScroll: true)
                                }
                                showMCPPopover = false
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(entry.tool)
                                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(InspectorTheme.accentBlue)
                                        Spacer()
                                        Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .monospacedDigit()
                                            .foregroundStyle(InspectorTheme.textMuted)
                                    }
                                    Text(entry.summary)
                                        .font(.system(size: 11))
                                        .foregroundStyle(InspectorTheme.textPrimary)
                                        .lineLimit(2)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .hoverRowHighlight(cornerRadius: 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 280)
            }
        }
        .frame(width: 330)
        .background(InspectorTheme.elevatedBg)
    }
}
