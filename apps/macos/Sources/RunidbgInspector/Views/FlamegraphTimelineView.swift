import SwiftUI

/// 底部调用时间轴：120Hz Animatable 视口缩放火焰图 + 32pt 迷你事件缩略轨 + 弹性播放头 + 污点级联光浪
struct FlamegraphTimelineView: View {
    @Bindable var model: TraceDocumentModel
    let miniMode: Bool

    @State private var dragStartPan: Double?
    @State private var taintRevealProgress: Double = 1.0
    @State private var lastTapLocation: CGPoint?
    @State private var lastTapTime: Date = .distantPast

    private let rowHeight: CGFloat = 17
    private let markerRailHeight: CGFloat = 20

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let total = max(1, model.totalInsns)
            let zoom = model.timelineZoom
            let viewSpan = 1.0 / zoom
            let viewStart = model.timelinePanOffset
            let maxVisibleDepth = miniMode
                ? 1
                : max(1, min(16, Int((height - markerRailHeight - 8) / (rowHeight + 2))))

            ZStack(alignment: .topLeading) {
                FlamegraphAnimatableCanvas(
                    nodes: model.callTreeReport?.nodes ?? [],
                    cryptoGroups: model.cryptoReport?.groups ?? [],
                    externalCalls: model.funcsReport?.externalCalls ?? [],
                    taintedIndices: model.taintedIndices,
                    hoveredNodeId: model.timelineHoveredNode?.id,
                    total: total,
                    miniMode: miniMode,
                    rowHeight: rowHeight,
                    markerRailHeight: markerRailHeight,
                    maxVisibleDepth: maxVisibleDepth,
                    viewStart: viewStart,
                    viewSpan: viewSpan,
                    taintRevealProgress: taintRevealProgress
                )

                // 独立播放头子视图：支持欠阻尼弹簧落位 + MCP 到达弹跳，且不触发火焰图 Canvas 全量重绘
                TimelinePlayheadOverlay(
                    model: model,
                    width: width,
                    height: height,
                    total: total,
                    viewStart: viewStart,
                    viewSpan: viewSpan
                )
            }
            .background(InspectorTheme.canvasBg)
            .contentShape(Rectangle())
            .onChange(of: model.taintRevealToken) { _, _ in
                taintRevealProgress = 0.0
                withAnimation(.easeOut(duration: 0.34)) {
                    taintRevealProgress = 1.0
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let pt):
                    let hit = hitTest(
                        point: pt,
                        width: width,
                        height: height,
                        total: total,
                        viewStart: viewStart,
                        viewSpan: viewSpan,
                        maxVisibleDepth: maxVisibleDepth
                    )
                    if model.timelineHoveredIdx != hit.idx {
                        model.timelineHoveredIdx = hit.idx
                    }
                    if model.timelineHoveredNode?.id != hit.node?.id {
                        model.timelineHoveredNode = hit.node
                    }
                case .ended:
                    if model.timelineHoveredNode != nil {
                        model.timelineHoveredNode = nil
                    }
                    if model.timelineHoveredIdx != nil {
                        model.timelineHoveredIdx = nil
                    }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if abs(value.translation.width) > 4 && zoom > 1.0 {
                            if dragStartPan == nil { dragStartPan = model.timelinePanOffset }
                            let deltaNorm = -Double(value.translation.width) / Double(width) * viewSpan
                            model.timelinePanOffset = max(0, min(1.0 - viewSpan, (dragStartPan ?? 0) + deltaNorm))
                        }
                    }
                    .onEnded { value in
                        if abs(value.translation.width) <= 4 {
                            let hit = hitTest(
                                point: value.location,
                                width: width,
                                height: height,
                                total: total,
                                viewStart: viewStart,
                                viewSpan: viewSpan,
                                maxVisibleDepth: maxVisibleDepth
                            )
                            let now = Date()
                            let isDoubleClick: Bool = {
                                guard let prev = lastTapLocation,
                                      now.timeIntervalSince(lastTapTime) < 0.32 else { return false }
                                return hypot(prev.x - value.location.x, prev.y - value.location.y) < 8
                            }()
                            lastTapLocation = value.location
                            lastTapTime = now

                            if miniMode {
                                // P0 修复：迷你轨始终执行 scrubbing 精确定位到点击时刻，绝不被根函数拉回 #0
                                model.selectRow(hit.idx, pushHistory: true, requestScroll: true)
                            } else if isDoubleClick, let node = hit.node {
                                // 双击火焰块：120Hz 丝滑推拉缩放到该函数区间
                                withAnimation(MotionCurve.zoomSpring) {
                                    model.zoomToTimelineRange(startIdx: node.startIdx, endIdx: node.endIdx)
                                }
                                model.selectRow(node.startIdx, pushHistory: true, requestScroll: true)
                            } else if let node = hit.node {
                                model.selectRow(node.startIdx, pushHistory: true, requestScroll: true)
                            } else {
                                model.selectRow(hit.idx, pushHistory: true, requestScroll: true)
                            }
                        }
                        dragStartPan = nil
                    }
            )
        }
    }

    private func miniModeTargetDepth(in nodes: [CallTreeNodeItem]) -> Int {
        let depth0Count = nodes.lazy.filter { $0.depth == 0 }.count
        if depth0Count <= 1, nodes.contains(where: { $0.depth == 1 }) {
            return 1
        }
        return 0
    }

    private func hitTest(
        point: CGPoint,
        width: CGFloat,
        height: CGFloat,
        total: Int,
        viewStart: Double,
        viewSpan: Double,
        maxVisibleDepth: Int
    ) -> (idx: Int, node: CallTreeNodeItem?) {
        let norm = viewStart + (Double(point.x) / Double(width)) * viewSpan
        let idx = max(0, min(total - 1, Int(norm * Double(total))))
        let nodes = model.callTreeReport?.nodes ?? []

        if miniMode {
            // 仅在悬停上层调用带时返回对应节点供 header 预览；点击逻辑始终走 hit.idx
            if point.y <= 15 {
                let targetDepth = miniModeTargetDepth(in: nodes)
                let node = nodes.first {
                    $0.depth == targetDepth && $0.startIdx <= idx && idx <= $0.endIdx
                }
                return (idx, node)
            }
            return (idx, nil)
        }

        let depth = Int((point.y - 4) / (rowHeight + 2))
        if point.y < height - markerRailHeight && depth >= 0 && depth < maxVisibleDepth {
            let node = nodes.first {
                $0.depth == depth && $0.startIdx <= idx && idx <= $0.endIdx
            }
            return (idx, node)
        }
        return (idx, nil)
    }
}

// MARK: - 120Hz Animatable Flamegraph Canvas (Smooth Zoom / Pan + Left-to-Right Taint Cascade)

private struct FlamegraphAnimatableCanvas: View, Animatable {
    let nodes: [CallTreeNodeItem]
    let cryptoGroups: [CryptoGroupItem]
    let externalCalls: [ExternalCallItem]
    let taintedIndices: Set<UInt64>
    let hoveredNodeId: Int?
    let total: Int
    let miniMode: Bool
    let rowHeight: CGFloat
    let markerRailHeight: CGFloat
    let maxVisibleDepth: Int

    var viewStart: Double
    var viewSpan: Double
    var taintRevealProgress: Double

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, Double> {
        get {
            AnimatablePair(AnimatablePair(viewStart, viewSpan), taintRevealProgress)
        }
        set {
            viewStart = newValue.first.first
            viewSpan = max(1.0 / 256.0, newValue.first.second)
            taintRevealProgress = newValue.second
        }
    }

    var body: some View {
        let viewEnd = min(1.0, viewStart + viewSpan)

        Canvas { ctx, size in
            // Subtle vertical grid lines
            let gridStep = size.width / 8
            var gridPath = Path()
            for i in 1..<8 {
                let x = CGFloat(i) * gridStep
                gridPath.move(to: CGPoint(x: x, y: 0))
                gridPath.addLine(to: CGPoint(x: x, y: size.height))
            }
            ctx.stroke(gridPath, with: .color(.white.opacity(0.035)), lineWidth: 0.5)

            if miniMode {
                // Mini 32pt mode: single-root traces render depth-1 child phases matching Figma Screen 2
                let depth0Count = nodes.lazy.filter { $0.depth == 0 }.count
                let targetDepth = (depth0Count <= 1 && nodes.contains(where: { $0.depth == 1 })) ? 1 : 0
                let bandY: CGFloat = 3
                let bandH: CGFloat = 10

                // Subtle baseline under mini phase band
                ctx.fill(
                    Path(roundedRect: CGRect(x: 0, y: bandY, width: size.width, height: bandH), cornerRadius: 1.5),
                    with: .color(Color.white.opacity(0.035))
                )

                for node in nodes where node.depth == targetDepth {
                    let ns = Double(node.startIdx) / Double(total)
                    let ne = Double(node.endIdx + 1) / Double(total)
                    if ne < viewStart || ns > viewEnd { continue }
                    let x0 = CGFloat((max(ns, viewStart) - viewStart) / viewSpan) * size.width
                    let x1 = CGFloat((min(ne, viewEnd) - viewStart) / viewSpan) * size.width
                    let rect = CGRect(x: x0, y: bandY, width: max(1.5, x1 - x0), height: bandH)
                    let isHovered = hoveredNodeId == node.id
                    let baseColor = InspectorTheme.flameColor(for: node.targetPc, depth: targetDepth)
                    ctx.fill(
                        Path(roundedRect: rect, cornerRadius: 1.5),
                        with: .color(baseColor.opacity(isHovered ? 0.95 : 0.78))
                    )
                }

                drawMarkerRail(
                    ctx: ctx,
                    size: size,
                    railY: 16,
                    railH: size.height - 16,
                    viewEnd: viewEnd
                )
            } else {
                // Full resizable mode: dynamic depth flamegraph + bottom marker rail
                for node in nodes where node.depth < maxVisibleDepth {
                    let ns = Double(node.startIdx) / Double(total)
                    let ne = Double(node.endIdx + 1) / Double(total)
                    if ne < viewStart || ns > viewEnd { continue }

                    let x0 = CGFloat((max(ns, viewStart) - viewStart) / viewSpan) * size.width
                    let x1 = CGFloat((min(ne, viewEnd) - viewStart) / viewSpan) * size.width
                    let barW = max(1.5, x1 - x0)
                    let y = CGFloat(node.depth) * (rowHeight + 2) + 4
                    let rect = CGRect(x: x0, y: y, width: barW, height: rowHeight)

                    let isHovered = hoveredNodeId == node.id
                    let baseColor = InspectorTheme.flameColor(for: node.targetPc, depth: node.depth)
                    let fillOpacity = isHovered ? 0.96 : 0.76

                    ctx.fill(
                        Path(roundedRect: rect, cornerRadius: 2.0),
                        with: .color(baseColor.opacity(fillOpacity))
                    )
                    if isHovered {
                        ctx.stroke(
                            Path(roundedRect: rect, cornerRadius: 2.0),
                            with: .color(.white.opacity(0.85)),
                            lineWidth: 1.0
                        )
                    }

                    if barW > 48 {
                        let label = node.pct >= 1.0
                            ? "\(node.loc) (\(String(format: "%.1f%%", node.pct)))"
                            : node.loc
                        let text = Text(label)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white)
                        let textRect = rect.insetBy(dx: 5, dy: 1)
                        ctx.drawLayer { layerCtx in
                            layerCtx.clip(to: Path(textRect))
                            layerCtx.draw(
                                text,
                                at: CGPoint(x: textRect.minX, y: textRect.midY),
                                anchor: .leading
                            )
                        }
                    }
                }

                let railY = size.height - markerRailHeight
                drawMarkerRail(
                    ctx: ctx,
                    size: size,
                    railY: railY,
                    railH: markerRailHeight,
                    viewEnd: viewEnd
                )
            }
        }
    }

    private func drawMarkerRail(
        ctx: GraphicsContext,
        size: CGSize,
        railY: CGFloat,
        railH: CGFloat,
        viewEnd: Double
    ) {
        var sep = Path()
        sep.move(to: CGPoint(x: 0, y: railY))
        sep.addLine(to: CGPoint(x: size.width, y: railY))
        ctx.stroke(sep, with: .color(.white.opacity(0.08)), lineWidth: 0.5)

        for grp in cryptoGroups {
            let cs = Double(grp.startIdx) / Double(total)
            let ce = Double(grp.endIdx + 1) / Double(total)
            if ce < viewStart || cs > viewEnd { continue }
            let x0 = CGFloat((max(cs, viewStart) - viewStart) / viewSpan) * size.width
            let x1 = CGFloat((min(ce, viewEnd) - viewStart) / viewSpan) * size.width
            let r = CGRect(x: x0, y: railY + 2, width: max(3, x1 - x0), height: 3)
            ctx.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(InspectorTheme.accentIndigo))
        }

        // 合批绘制污点刻线（按像素列去重，大幅提升 120Hz 性能）+ 左→右级联点亮动效
        if !taintedIndices.isEmpty {
            let revealMaxX = size.width * CGFloat(taintRevealProgress)
            var seenCols = Set<Int>()
            var taintPath = Path()
            let tickH = max(4, railH - 5)
            for idx in taintedIndices {
                let pos = Double(idx) / Double(total)
                if pos < viewStart || pos > viewEnd { continue }
                let x = CGFloat((pos - viewStart) / viewSpan) * size.width
                if x > revealMaxX { continue }
                let col = Int(x)
                if seenCols.insert(col).inserted {
                    taintPath.addRect(CGRect(x: x - 0.75, y: railY + 2.5, width: 1.5, height: tickH))
                }
            }
            ctx.fill(taintPath, with: .color(InspectorTheme.taintMagenta.opacity(0.90)))
        }

        for ext in externalCalls {
            let pos = Double(ext.firstIdx) / Double(total)
            if pos < viewStart || pos > viewEnd { continue }
            let x = CGFloat((pos - viewStart) / viewSpan) * size.width
            let cy = railY + railH / 2
            var diamond = Path()
            let r: CGFloat = ext.kind == "jni" ? (miniMode ? 3.2 : 4.0) : (miniMode ? 2.4 : 2.8)
            diamond.move(to: CGPoint(x: x, y: cy - r))
            diamond.addLine(to: CGPoint(x: x + r, y: cy))
            diamond.addLine(to: CGPoint(x: x, y: cy + r))
            diamond.addLine(to: CGPoint(x: x - r, y: cy))
            diamond.closeSubpath()
            let col = ext.kind == "jni" ? InspectorTheme.jniGold : InspectorTheme.hleSteel
            ctx.fill(diamond, with: .color(col))
        }
    }
}

// MARK: - Isolated Elastic Playhead Overlay (Decoupled from Flamegraph Canvas Redraws)

private struct TimelinePlayheadOverlay: View {
    @Bindable var model: TraceDocumentModel
    let width: CGFloat
    let height: CGFloat
    let total: Int
    let viewStart: Double
    let viewSpan: Double

    @State private var capPopped = false

    var body: some View {
        let viewEnd = min(1.0, viewStart + viewSpan)
        let playheadNorm = Double(model.selectedIdx) / Double(total)

        Group {
            if playheadNorm >= viewStart && playheadNorm <= viewEnd {
                let px = CGFloat((playheadNorm - viewStart) / viewSpan) * width
                ZStack(alignment: .top) {
                    Rectangle()
                        .fill(Color.white.opacity(0.88))
                        .frame(width: 1, height: height)
                    PlayheadCapShape()
                        .fill(InspectorTheme.accentBlue)
                        .frame(width: 8, height: 5)
                        .scaleEffect(capPopped ? 1.45 : 1.0, anchor: .top)
                }
                .frame(width: 8, height: height)
                .offset(x: px - 4)
                .allowsHitTesting(false)
                .animation(MotionCurve.playheadSpring, value: model.selectedIdx)
                .animation(MotionCurve.zoomSpring, value: viewStart)
                .animation(MotionCurve.zoomSpring, value: viewSpan)
            }
        }
        .onChange(of: model.mcpArrivalToken) { _, _ in
            withAnimation(.spring(duration: 0.22, bounce: 0.35)) {
                capPopped = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(240)) {
                withAnimation(.spring(duration: 0.24, bounce: 0.15)) {
                    capPopped = false
                }
            }
        }
    }
}

private struct PlayheadCapShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
