import SwiftUI

/// 高质感物理弹簧曲线与悬浮微交互（带轻微回弹阻尼，突出原生 macOS 触感与 MCP 联动爽感）
enum MotionCurve {
    static let tabGlide       = Animation.spring(duration: 0.26, bounce: 0.16)
    static let panelSlide     = Animation.spring(duration: 0.28, bounce: 0.10)
    static let modalPop       = Animation.spring(duration: 0.22, bounce: 0.16)
    static let modalDismiss   = Animation.easeIn(duration: 0.12)
    static let toastSpring    = Animation.spring(duration: 0.30, bounce: 0.22)
    static let playheadSpring = Animation.spring(duration: 0.34, bounce: 0.16)
    static let zoomSpring     = Animation.spring(duration: 0.32, bounce: 0.08)
    static let numericTick    = Animation.spring(duration: 0.22, bounce: 0.10)
    static let badgePop       = Animation.spring(duration: 0.28, bounce: 0.24)
    static let microHover     = Animation.easeOut(duration: 0.10)
}

private struct HoverRowHighlightModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isHovered ? tint : Color.clear)
            )
            .animation(MotionCurve.microHover, value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

extension View {
    func hoverRowHighlight(cornerRadius: CGFloat = 5, tint: Color = Color.white.opacity(0.055)) -> some View {
        modifier(HoverRowHighlightModifier(cornerRadius: cornerRadius, tint: tint))
    }
}
