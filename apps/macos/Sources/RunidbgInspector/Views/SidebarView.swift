import SwiftUI

/// Xcode 风格左侧导航栏：28pt 紧凑图标切换条 + 过滤框 + 5 类索引视图
struct SidebarView: View {
    @Bindable var model: TraceDocumentModel
    @Namespace private var navIndicatorNS

    var body: some View {
        VStack(spacing: 0) {
            // 28pt Xcode-style icon-only navigator strip
            HStack(spacing: 0) {
                ForEach(SidebarTab.allCases) { tab in
                    let active = model.sidebarTab == tab
                    Button {
                        withAnimation(MotionCurve.tabGlide) {
                            model.sidebarTab = tab
                        }
                    } label: {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Image(systemName: tab.icon)
                                .font(.system(size: 12, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? InspectorTheme.accentBlue : InspectorTheme.textSecondary)
                            Spacer(minLength: 0)
                            ZStack {
                                if active {
                                    Rectangle()
                                        .fill(InspectorTheme.accentBlue)
                                        .frame(height: 1.5)
                                        .matchedGeometryEffect(id: "navLine", in: navIndicatorNS)
                                }
                            }
                            .frame(height: 1.5)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(tab.rawValue)
                }
            }
            .padding(.horizontal, 4)
            .background(InspectorTheme.panelHeaderBg)

            InspectorHairline()

            // Compact filter field
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(InspectorTheme.textMuted)
                TextField("过滤\(model.sidebarTab.rawValue)…", text: $model.sidebarFilter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !model.sidebarFilter.isEmpty {
                    Button {
                        model.sidebarFilter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(InspectorTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(InspectorTheme.canvasBg.opacity(0.8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                    )
            )
            .padding(.horizontal, 8)
            .padding(.vertical, 6)

            InspectorHairline()

            switch model.sidebarTab {
            case .funcs:
                funcsListView
            case .calltree:
                callTreeListView
            case .strings:
                stringsListView
            case .crypto:
                cryptoListView
            case .bookmarks:
                bookmarksListView
            }
        }
        .background(InspectorTheme.elevatedBg)
    }

    // MARK: - 1. Functions & External JNI/HLE

    private var funcsListView: some View {
        let q = model.sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let externals = (model.funcsReport?.externalCalls ?? []).filter {
            q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)
        }
        let internals = (model.funcsReport?.functions ?? []).filter {
            q.isEmpty
                || $0.loc.localizedCaseInsensitiveContains(q)
                || ($0.symbolName?.localizedCaseInsensitiveContains(q) ?? false)
        }

        return ScrollView {
            if externals.isEmpty && internals.isEmpty {
                emptyListHint(q.isEmpty ? "暂无函数信息" : "无匹配函数")
            } else {
            LazyVStack(alignment: .leading, spacing: 2) {
                if !externals.isEmpty {
                    sectionHeader("外部调用 (\(externals.count))")
                    ForEach(externals) { ext in
                        Button {
                            model.selectRow(ext.firstIdx, pushHistory: true, requestScroll: true)
                        } label: {
                            HStack(spacing: 6) {
                                Text(ext.kind.uppercased())
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(
                                        (ext.kind == "jni" ? InspectorTheme.jniGold : InspectorTheme.hleSteel).opacity(0.16),
                                        in: RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    )
                                    .foregroundStyle(ext.kind == "jni" ? InspectorTheme.jniGold : InspectorTheme.hleSteel)

                                Text(ext.name)
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(InspectorTheme.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)

                                Spacer()

                                Text("×\(ext.callCount)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(InspectorTheme.textMuted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                            .hoverRowHighlight(cornerRadius: 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                sectionHeader("内部函数 (\(internals.count))")
                ForEach(internals) { fn in
                    Button {
                        model.selectRow(fn.firstIdx, pushHistory: true, requestScroll: true)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Text(fn.symbolName ?? fn.loc)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(InspectorTheme.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(String(format: "%.1f%%", fn.pct))
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(fn.pct >= 15 ? InspectorTheme.callAmber : InspectorTheme.textSecondary)
                            }
                            HStack(spacing: 6) {
                                Text("\(fn.totalInsns) insns")
                                Text("×\(fn.callCount)")
                                Text("#\(fn.firstIdx)")
                                if fn.hasPrologue {
                                    Text("PRO")
                                        .foregroundStyle(InspectorTheme.passEmerald)
                                }
                                ForEach(fn.cryptoTags, id: \.self) { tag in
                                    Text(tag)
                                        .foregroundStyle(InspectorTheme.accentIndigo)
                                }
                            }
                            .font(.system(size: 9.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(InspectorTheme.textMuted)

                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                                        .fill(Color.white.opacity(0.06))
                                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                                        .fill(
                                            fn.pct >= 15
                                                ? InspectorTheme.callAmber.opacity(0.75)
                                                : InspectorTheme.accentBlue.opacity(0.65)
                                        )
                                        .frame(width: max(2, g.size.width * min(1.0, fn.pct / 100.0)))
                                }
                            }
                            .frame(height: 2)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .hoverRowHighlight(cornerRadius: 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            }
        }
    }

    // MARK: - 2. CallTree

    private var callTreeListView: some View {
        let q = model.sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let nodes = (model.callTreeReport?.nodes ?? []).filter {
            q.isEmpty || $0.loc.localizedCaseInsensitiveContains(q)
        }
        return ScrollView {
            if nodes.isEmpty {
                emptyListHint(q.isEmpty ? "暂无调用树" : "无匹配调用节点")
            } else {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(nodes) { node in
                    Button {
                        model.selectRow(node.startIdx, pushHistory: true, requestScroll: true)
                    } label: {
                        HStack(spacing: 5) {
                            Color.clear.frame(width: CGFloat(min(node.depth, 8)) * 10, height: 1)
                            Circle()
                                .fill(InspectorTheme.flameColor(for: node.targetPc, depth: node.depth))
                                .frame(width: 6, height: 6)
                            Text(node.loc)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(InspectorTheme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(String(format: "%.1f%%", node.pct))
                                .font(.system(size: 10, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(InspectorTheme.textMuted)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .hoverRowHighlight(cornerRadius: 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            }
        }
    }

    // MARK: - 3. Strings

    private var stringsListView: some View {
        let q = model.sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = (model.stringsReport?.strings ?? []).filter {
            q.isEmpty || $0.value.localizedCaseInsensitiveContains(q) || formatHex($0.addr).localizedCaseInsensitiveContains(q)
        }
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Toggle("仅写", isOn: $model.stringsOnlyWrites)
                    .toggleStyle(.checkbox)
                    .onChange(of: model.stringsOnlyWrites) { _, _ in model.reloadStrings() }
                Toggle("最终态", isOn: $model.stringsFinalOnly)
                    .toggleStyle(.checkbox)
                    .onChange(of: model.stringsFinalOnly) { _, _ in model.reloadStrings() }
                Spacer()
                Text("\(items.count)")
                    .monospacedDigit()
                    .foregroundStyle(InspectorTheme.textMuted)
            }
            .font(.system(size: 10.5))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)

            InspectorHairline()

            ScrollView {
                if items.isEmpty {
                    emptyListHint(q.isEmpty ? "暂无字符串" : "无匹配字符串")
                } else {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(items) { item in
                        Button {
                            model.selectRow(item.idx, pushHistory: true, requestScroll: true)
                            model.jumpToAddressInMem(item.addr, len: max(64, min(256, item.byteLen + 16)))
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\"\(item.value)\"")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(InspectorTheme.immMint)
                                    .lineLimit(2)
                                HStack(spacing: 6) {
                                    Text("#\(item.idx)")
                                    Text(formatHex(item.addr))
                                    Text("\(item.byteLen)B")
                                    Text(item.source)
                                        .foregroundStyle(InspectorTheme.memWriteCyan)
                                }
                                .font(.system(size: 9.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(InspectorTheme.textMuted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .hoverRowHighlight(cornerRadius: 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("反向污点 (1B)") {
                                model.runTaint(mode: "backward", memAddr: item.addr, len: 1, anchorIdx: item.idx)
                            }
                            Button("反编译 (前 8B)") {
                                model.runDecompile(memAddr: item.addr, len: min(8, item.byteLen), anchorIdx: item.idx)
                            }
                            Button("查看内存") {
                                model.selectRow(item.idx, pushHistory: true, requestScroll: true)
                                model.jumpToAddressInMem(item.addr, len: max(64, item.byteLen + 16))
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - 4. Crypto

    private var cryptoListView: some View {
        let q = model.sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = (model.cryptoReport?.groups ?? []).filter {
            q.isEmpty || $0.algorithm.localizedCaseInsensitiveContains(q) || $0.loc.localizedCaseInsensitiveContains(q)
        }
        return ScrollView {
            if groups.isEmpty {
                VStack(spacing: 6) {
                    Text("无密码学常量命中")
                        .font(.system(size: 11.5))
                        .foregroundStyle(InspectorTheme.textMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 36)
            } else {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(groups) { g in
                        Button {
                            model.selectRow(g.startIdx, pushHistory: true, requestScroll: true)
                        } label: {
                            VStack(alignment: .leading, spacing: 2.5) {
                                HStack {
                                    Text(g.algorithm)
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(InspectorTheme.accentIndigo)
                                    Spacer()
                                    Text("×\(g.hitCount)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(InspectorTheme.textMuted)
                                }
                                Text("\(g.loc)  #\(g.startIdx)..#\(g.endIdx)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(InspectorTheme.textSecondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .hoverRowHighlight(cornerRadius: 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - 5. Bookmarks

    private var bookmarksListView: some View {
        let q = model.sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = model.bookmarks.filter {
            q.isEmpty
                || $0.note.localizedCaseInsensitiveContains(q)
                || $0.loc.localizedCaseInsensitiveContains(q)
                || "#\($0.idx)".localizedCaseInsensitiveContains(q)
        }
        return ScrollView {
            if items.isEmpty {
                VStack(spacing: 6) {
                    Text(model.bookmarks.isEmpty ? "无书签" : "无匹配书签")
                        .font(.system(size: 11.5))
                        .foregroundStyle(InspectorTheme.textMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 36)
            } else {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(items) { bm in
                        Button {
                            model.selectRow(bm.idx, pushHistory: true, requestScroll: true)
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "bookmark.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(InspectorTheme.accentBlue)
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text("#\(bm.idx)  \(bm.note)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(InspectorTheme.textPrimary)
                                    Text(bm.loc)
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(InspectorTheme.textMuted)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .hoverRowHighlight(cornerRadius: 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
            }
        }
    }

    private func emptyListHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(InspectorTheme.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.top, 36)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(InspectorTheme.textMuted)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 3)
    }
}
