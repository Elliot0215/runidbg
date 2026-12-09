import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Native macOS Unified NSToolbar Delegate

@MainActor
private final class WorkbenchToolbarDelegate: NSObject, NSToolbarDelegate {
    static let leadingID = NSToolbarItem.Identifier("dev.runidbg.toolbar.leading")
    static let elfID = NSToolbarItem.Identifier("dev.runidbg.toolbar.elf")
    static let trailingID = NSToolbarItem.Identifier("dev.runidbg.toolbar.trailing")

    private let model: TraceDocumentModel

    init(model: TraceDocumentModel) {
        self.model = model
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.leadingID, Self.elfID, .flexibleSpace, Self.trailingID]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.leadingID, Self.elfID, .flexibleSpace, Self.trailingID]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.isBordered = false

        let host: NSView
        switch itemIdentifier {
        case Self.leadingID:
            item.isNavigational = true
            item.label = "导航"
            item.paletteLabel = "导航"
            item.visibilityPriority = .high
            let h = NSHostingView(rootView: ToolbarLeadingClusterView(model: model).preferredColorScheme(.dark))
            h.translatesAutoresizingMaskIntoConstraints = false
            h.sizingOptions = .intrinsicContentSize
            host = h
        case Self.elfID:
            item.label = "ELF 符号"
            item.paletteLabel = "ELF 符号"
            item.visibilityPriority = .low
            let h = NSHostingView(rootView: ToolbarElfClusterView(model: model).preferredColorScheme(.dark))
            h.translatesAutoresizingMaskIntoConstraints = false
            h.sizingOptions = .intrinsicContentSize
            host = h
        case Self.trailingID:
            item.label = "工具"
            item.paletteLabel = "工具"
            item.visibilityPriority = .high
            let h = NSHostingView(rootView: ToolbarTrailingClusterView(model: model).preferredColorScheme(.dark))
            h.translatesAutoresizingMaskIntoConstraints = false
            h.sizingOptions = .intrinsicContentSize
            host = h
        default:
            return nil
        }
        item.view = host
        return item
    }
}

// MARK: - Deterministic Native Multi-Window Manager (Unified NSToolbar + Clean Standard Chrome)

@MainActor
final class TraceWindowManager: NSObject, NSWindowDelegate {
    static let shared = TraceWindowManager()

    private struct WindowEntry {
        let window: NSWindow
        let model: TraceDocumentModel
        let toolbarDelegate: WorkbenchToolbarDelegate
    }

    private var entries: [String: WindowEntry] = [:]
    private var lastCascadePoint: NSPoint = .zero

    private override init() {
        super.init()
    }

    func openTrace(url: URL, activate: Bool = false) {
        let canonURL = url.standardizedFileURL.resolvingSymlinksInPath()
        let key = canonURL.path
        guard FileManager.default.fileExists(atPath: key) else { return }

        if let existing = entries[key] {
            MCPLiveCenter.shared.markFocused(model: existing.model)
            if activate {
                existing.window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            } else {
                existing.window.orderFront(nil)
            }
            return
        }

        let model = TraceDocumentModel(url: canonURL)
        MCPLiveCenter.shared.register(model: model, makeFocused: true)

        let rootView = WorkbenchView(model: model)
            .preferredColorScheme(.dark)
        let hosting = NSHostingController(rootView: rootView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1460, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 960, height: 600)
        window.title = canonURL.lastPathComponent
        window.representedURL = canonURL
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .line
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = InspectorTheme.nsCanvasBg
        window.isReleasedWhenClosed = false

        let tbDelegate = WorkbenchToolbarDelegate(model: model)
        let toolbar = NSToolbar(identifier: "RunidbgWorkbenchToolbar")
        toolbar.delegate = tbDelegate
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        window.contentViewController = hosting
        window.delegate = self

        if entries.isEmpty {
            window.center()
            lastCascadePoint = window.cascadeTopLeft(from: .zero)
        } else {
            lastCascadePoint = window.cascadeTopLeft(from: lastCascadePoint)
        }

        entries[key] = WindowEntry(window: window, model: model, toolbarDelegate: tbDelegate)
        if activate {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            window.orderFront(nil)
        }
    }

    func isTraceWindow(_ win: NSWindow?) -> Bool {
        guard let win else { return false }
        return entries.values.contains { $0.window === win }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        if let entry = entries.values.first(where: { $0.window === win }) {
            MCPLiveCenter.shared.markFocused(model: entry.model)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        let closing = entries.filter { $0.value.window === win }
        for (k, entry) in closing {
            entry.model.close()
            MCPLiveCenter.shared.unregister(model: entry.model)
            entries.removeValue(forKey: k)
        }
        win.toolbar = nil
        win.delegate = nil
        win.contentViewController = nil
    }
}

// MARK: - AppDelegate (CLI Args, Finder Open, Dock Reopen, MCP Socket)

final class AppDelegate: NSObject, NSApplicationDelegate {
    var openWelcomeWindowHandler: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)

        Task { @MainActor in
            NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: nil,
                queue: .main
            ) { note in
                let win = note.object as? NSWindow
                Task { @MainActor in
                    if !TraceWindowManager.shared.isTraceWindow(win) {
                        MCPLiveCenter.shared.clearFocus()
                    }
                }
            }

            MCPLiveCenter.shared.openTraceWindowHandler = { url in
                TraceWindowManager.shared.openTrace(url: url, activate: false)
            }
            MCPLiveSocketServer.shared.start()

            let args = Array(CommandLine.arguments.dropFirst())
            var openedAny = false
            for arg in args {
                if arg.hasPrefix("-") { continue }
                let url = URL(fileURLWithPath: arg).standardizedFileURL
                let ext = url.pathExtension.lowercased()
                if (ext == "rtrace" || ext == "idx"), FileManager.default.fileExists(atPath: url.path) {
                    TraceWindowManager.shared.openTrace(url: url, activate: true)
                    openedAny = true
                }
            }
            if openedAny {
                try? await Task.sleep(for: .milliseconds(80))
                for win in NSApp.windows where win.title == "Runidbg Inspector" {
                    win.orderOut(nil)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            Task { @MainActor in
                self.openWelcomeWindowHandler?()
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MCPLiveSocketServer.shared.stop()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                let ext = url.pathExtension.lowercased()
                if ext == "rtrace" || ext == "idx" {
                    TraceWindowManager.shared.openTrace(url: url, activate: true)
                }
            }
        }
    }
}

// MARK: - Main macOS App

@main
struct RunidbgInspectorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    private let mcpLive = MCPLiveCenter.shared

    private var activeModel: TraceDocumentModel? {
        mcpLive.activeModel
    }

    var body: some Scene {
        Window("Runidbg Inspector", id: "welcome") {
            WelcomeView()
                .preferredColorScheme(.dark)
                .onAppear {
                    appDelegate.openWelcomeWindowHandler = {
                        openWindow(id: "welcome")
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 680, height: 420)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开…") {
                    openTracePanel { url in
                        TraceWindowManager.shared.openTrace(url: url, activate: true)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("显示欢迎窗口") {
                    openWindow(id: "welcome")
                }
                .keyboardShortcut("1", modifiers: [.command, .shift])
            }

            CommandMenu("导航") {
                Button("快速跳转…") {
                    activeModel?.showCommandPalette.toggle()
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(!mcpLive.hasActiveWindow)

                Button("搜索…") {
                    if let m = activeModel {
                        withAnimation(MotionCurve.panelSlide) {
                            m.bottomDockTab = .search
                            m.showBottomDock = true
                            m.timelineMiniMode = false
                        }
                        m.searchFocusToken &+= 1
                    }
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!mcpLive.hasActiveWindow)

                Divider()

                Button("后退") {
                    activeModel?.goBack()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!(activeModel?.canGoBack ?? false))

                Button("前进") {
                    activeModel?.goForward()
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!(activeModel?.canGoForward ?? false))
            }

            CommandGroup(after: .sidebar) {
                Button("显示/隐藏左侧导航栏") {
                    activeModel?.showLeftSidebar.toggle()
                }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(!mcpLive.hasActiveWindow)

                Button("显示/隐藏右侧检查器") {
                    activeModel?.showRightInspector.toggle()
                }
                .keyboardShortcut("0", modifiers: [.command, .option])
                .disabled(!mcpLive.hasActiveWindow)

                Divider()

                Button("切换迷你时间轴") {
                    if let m = activeModel {
                        withAnimation(MotionCurve.panelSlide) {
                            m.bottomDockTab = .timeline
                            m.showBottomDock = true
                            m.timelineMiniMode.toggle()
                        }
                    }
                }
                .keyboardShortcut("1", modifiers: [.command, .option])
                .disabled(!mcpLive.hasActiveWindow)

                Button("显示/隐藏底部时间轴与抽屉") {
                    withAnimation(MotionCurve.panelSlide) {
                        activeModel?.showBottomDock.toggle()
                    }
                }
                .keyboardShortcut("2", modifiers: [.command, .option])
                .disabled(!mcpLive.hasActiveWindow)
            }

            CommandMenu("分析") {
                Button("对当前选中指令执行反向污点 (X0)") {
                    if let m = activeModel {
                        let reg = m.regsSnapshot?.regs.first(where: { $0.changed })?.name ?? "X0"
                        m.runTaint(mode: "backward", regName: reg, anchorIdx: m.selectedIdx)
                    }
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!mcpLive.hasActiveWindow)

                Button("反编译当前指令切片") {
                    if let m = activeModel {
                        let reg = m.regsSnapshot?.regs.first(where: { $0.changed })?.name ?? "X0"
                        m.runDecompile(regName: reg, anchorIdx: m.selectedIdx)
                    }
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!mcpLive.hasActiveWindow)

                Divider()

                Button("复制上下文 (Markdown)") {
                    activeModel?.copyContextMarkdown()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!mcpLive.hasActiveWindow)

                Divider()

                Toggle("跟随 MCP 视图", isOn: Binding(
                    get: { MCPLiveCenter.shared.followMCP },
                    set: { MCPLiveCenter.shared.followMCP = $0 }
                ))
                .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
    }
}

// MARK: - Understated Native Welcome View

struct WelcomeView: View {
    @State private var isDropTargeted = false
    private let recentStore = RecentTracesStore.shared
    private let mcpLive = MCPLiveCenter.shared

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                            )
                            .frame(width: 42, height: 42)
                        Image(systemName: "cpu")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(InspectorTheme.textPrimary)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Runidbg Inspector")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(InspectorTheme.textPrimary)
                        Text("ARM64 Execution Trace Inspector")
                            .font(.system(size: 11.5))
                            .foregroundStyle(InspectorTheme.textSecondary)
                    }
                }

                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(isDropTargeted ? InspectorTheme.accentBlue : InspectorTheme.textSecondary)
                    Text("拖入 .rtrace 或 .idx 文件")
                        .font(.system(size: 12.5))
                        .foregroundStyle(InspectorTheme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 34)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isDropTargeted ? InspectorTheme.accentBlue.opacity(0.08) : InspectorTheme.canvasBg.opacity(0.55))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isDropTargeted ? InspectorTheme.accentBlue : Color.white.opacity(0.12),
                                    style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                                )
                        )
                )

                HStack(spacing: 10) {
                    Button("打开…") {
                        openTracePanel { url in
                            TraceWindowManager.shared.openTrace(url: url, activate: true)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(InspectorTheme.accentBlue)
                    .controlSize(.regular)

                    Text("⌘O")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(InspectorTheme.textMuted)
                }

                Spacer()

                if mcpLive.isListening {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(InspectorTheme.passEmerald)
                            .frame(width: 6, height: 6)
                        Text("MCP 监听中")
                            .font(.system(size: 10.5))
                            .foregroundStyle(InspectorTheme.textMuted)
                    }
                }
            }
            .padding(.top, 44)
            .padding(.horizontal, 26)
            .padding(.bottom, 22)
            .frame(width: 360)
            .background(InspectorTheme.elevatedBg)

            InspectorHairline(axis: .vertical)

            VStack(alignment: .leading, spacing: 8) {
                Text("最近打开")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(InspectorTheme.textMuted)
                    .padding(.horizontal, 16)
                    .padding(.top, 20)

                if recentStore.urls.isEmpty {
                    Text("无历史记录")
                        .font(.system(size: 12))
                        .foregroundStyle(InspectorTheme.textMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(recentStore.urls, id: \.self) { url in
                                WelcomeRecentRow(url: url, onOpen: {
                                    TraceWindowManager.shared.openTrace(url: url, activate: true)
                                }, onRemove: {
                                    recentStore.remove(url: url)
                                })
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 14)
                    }
                }
            }
            .frame(width: 320, height: 420)
            .background(InspectorTheme.canvasBg)
        }
        .frame(width: 680, height: 420)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleWelcomeDrop(providers: providers)
        }
    }

    private func handleWelcomeDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolvedURL: URL? = {
                        if let data = item as? Data {
                            return URL(dataRepresentation: data, relativeTo: nil)
                        }
                        return item as? URL
                    }()
                    guard let fileURL = resolvedURL else { return }
                    Task { @MainActor in
                        let ext = fileURL.pathExtension.lowercased()
                        if ext == "rtrace" || ext == "idx" {
                            TraceWindowManager.shared.openTrace(url: fileURL, activate: true)
                        }
                    }
                }
            }
        }
        return handled
    }
}

private struct WelcomeRecentRow: View {
    let url: URL
    let onOpen: () -> Void
    let onRemove: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 9) {
                Image(systemName: "doc.text")
                    .font(.system(size: 13))
                    .foregroundStyle(InspectorTheme.textSecondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(InspectorTheme.textPrimary)
                        .lineLimit(1)
                    Text(url.deletingLastPathComponent().path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(InspectorTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.head)
                }

                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .hoverRowHighlight(cornerRadius: 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            Divider()
            Button("从列表移除") {
                onRemove()
            }
        }
    }
}

@MainActor
private func openTracePanel(onSelect: (URL) -> Void) {
    let panel = NSOpenPanel()
    panel.title = "打开 Trace 文件"
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = true
    var types: [UTType] = []
    if let rt = UTType(filenameExtension: "rtrace") { types.append(rt) }
    if let idx = UTType(filenameExtension: "idx") { types.append(idx) }
    if !types.isEmpty { panel.allowedContentTypes = types }
    if panel.runModal() == .OK {
        for url in panel.urls {
            onSelect(url)
        }
    }
}
