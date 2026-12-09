import AppKit
import SwiftUI

/// 原生 macOS Dark 中性炭灰视觉系统（对齐 Xcode / Instruments / Hopper Dark）
enum InspectorTheme {
    // MARK: - Neutral macOS Pro Dark Charcoal Surfaces
    static let canvasBg = Color(red: 0.102, green: 0.102, blue: 0.110)          // #1A1A1C
    static let altRowBg = Color(red: 0.118, green: 0.118, blue: 0.125)          // #1E1E20
    static let elevatedBg = Color(red: 0.129, green: 0.129, blue: 0.141)        // #212124
    static let panelHeaderBg = Color(red: 0.145, green: 0.145, blue: 0.157)     // #252528
    static let selectionBg = accentBlue.opacity(0.22)
    static let hairline = Color.white.opacity(0.09)

    // MARK: - Disciplined Apple System Semantic Accents
    static let accentBlue = Color(red: 0.039, green: 0.518, blue: 1.000)        // #0A84FF
    static let accentIndigo = Color(red: 0.455, green: 0.451, blue: 0.878)      // Muted Indigo
    static let callAmber = Color(red: 0.980, green: 0.647, blue: 0.145)         // Call / Diff Amber
    static let regIce = Color(red: 0.486, green: 0.780, blue: 0.941)            // Calm Register Teal
    static let immMint = Color(red: 0.467, green: 0.808, blue: 0.659)           // Soft Sage
    static let memWriteCyan = Color(red: 0.420, green: 0.753, blue: 0.918)      // Memory Write
    static let memReadViolet = Color(red: 0.545, green: 0.525, blue: 0.878)     // Memory Read
    static let taintMagenta = Color(red: 0.945, green: 0.278, blue: 0.431)      // Taint Rose
    static let passEmerald = Color(red: 0.220, green: 0.796, blue: 0.376)       // Verify Pass Green
    static let jniGold = Color(red: 0.961, green: 0.796, blue: 0.220)           // JNI / SVC
    static let hleSteel = Color(red: 0.424, green: 0.651, blue: 0.965)          // HLE External

    // MARK: - Typography Ink Hierarchy
    static let textPrimary = Color(red: 0.929, green: 0.933, blue: 0.945)       // #EDEEF1
    static let textSecondary = Color(red: 0.620, green: 0.631, blue: 0.663)     // #9EA1A9
    static let textMuted = Color(red: 0.494, green: 0.506, blue: 0.545)         // #7E818B (~4.6:1 on canvas)

    // MARK: - NSColor Equivalents (AppKit NSTableView)
    static let nsCanvasBg = NSColor(srgbRed: 0.102, green: 0.102, blue: 0.110, alpha: 1.0)
    static let nsAltRowBg = NSColor(srgbRed: 0.118, green: 0.118, blue: 0.125, alpha: 1.0)
    static let nsHeaderBg = NSColor(srgbRed: 0.145, green: 0.145, blue: 0.157, alpha: 1.0)
    static let nsHeaderHairline = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.09)
    static let nsSelectionBg = NSColor(srgbRed: 0.122, green: 0.227, blue: 0.369, alpha: 1.0)
    static let nsInactiveSelectionBg = NSColor(srgbRed: 0.196, green: 0.196, blue: 0.212, alpha: 1.0)
    static let nsTaintTintBg = NSColor(srgbRed: 0.945, green: 0.278, blue: 0.431, alpha: 0.09)
    static let nsTaintBar = NSColor(srgbRed: 0.945, green: 0.278, blue: 0.431, alpha: 0.88)
    static let nsSelectionBar = NSColor(srgbRed: 0.039, green: 0.518, blue: 1.000, alpha: 1.0)

    static let nsTextPrimary = NSColor(srgbRed: 0.929, green: 0.933, blue: 0.945, alpha: 1.0)
    static let nsTextSecondary = NSColor(srgbRed: 0.620, green: 0.631, blue: 0.663, alpha: 1.0)
    static let nsTextMuted = NSColor(srgbRed: 0.494, green: 0.506, blue: 0.545, alpha: 1.0)
    static let nsCallAmber = NSColor(srgbRed: 0.980, green: 0.647, blue: 0.145, alpha: 1.0)
    static let nsBranchCoral = NSColor(srgbRed: 0.945, green: 0.451, blue: 0.412, alpha: 1.0)
    static let nsRetRose = NSColor(srgbRed: 0.933, green: 0.396, blue: 0.541, alpha: 1.0)
    static let nsRegIce = NSColor(srgbRed: 0.486, green: 0.780, blue: 0.941, alpha: 1.0)
    static let nsImmMint = NSColor(srgbRed: 0.467, green: 0.808, blue: 0.659, alpha: 1.0)
    static let nsMemWriteCyan = NSColor(srgbRed: 0.420, green: 0.753, blue: 0.918, alpha: 1.0)
    static let nsMemReadViolet = NSColor(srgbRed: 0.545, green: 0.525, blue: 0.878, alpha: 1.0)
    static let nsJniGold = NSColor(srgbRed: 0.961, green: 0.796, blue: 0.220, alpha: 1.0)
    static let nsHleSteel = NSColor(srgbRed: 0.424, green: 0.651, blue: 0.965, alpha: 1.0)
    static let nsMnemonicDefault = NSColor(srgbRed: 0.847, green: 0.875, blue: 0.925, alpha: 1.0)

    // MARK: - Typography
    static let monoFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    static let monoBoldFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
    static let monoSmallFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)

    // MARK: - Instruments Flamegraph Palette
    static let flamePalette: [Color] = [
        Color(red: 0.18, green: 0.46, blue: 0.80),
        Color(red: 0.38, green: 0.38, blue: 0.76),
        Color(red: 0.18, green: 0.54, blue: 0.64),
        Color(red: 0.22, green: 0.58, blue: 0.42),
        Color(red: 0.76, green: 0.49, blue: 0.16),
        Color(red: 0.72, green: 0.29, blue: 0.40),
        Color(red: 0.34, green: 0.50, blue: 0.68),
        Color(red: 0.60, green: 0.49, blue: 0.22)
    ]

    static func flameColor(for pc: UInt64, depth: Int) -> Color {
        let hash = Int((pc &>> 2) ^ UInt64(depth * 31))
        let idx = abs(hash) % flamePalette.count
        return flamePalette[idx]
    }

    // Hoisted compiled regexes for 120Hz zero-allocation scrolling
    private static let arm64RegRegex = try? NSRegularExpression(
        pattern: #"\b([xwqvdsb]\d{1,2}|sp|fp|lr|xzr|wzr|tpidr_el0)\b"#,
        options: [.caseInsensitive]
    )
    private static let arm64ImmRegex = try? NSRegularExpression(
        pattern: #"(#-?0x[0-9a-fA-F]+|#-?\d+|\b0x[0-9a-fA-F]+\b)"#
    )

    static func highlightARM64Operands(_ operands: String) -> NSAttributedString {
        let out = NSMutableAttributedString(
            string: operands,
            attributes: [
                .font: monoFont,
                .foregroundColor: nsTextPrimary
            ]
        )
        let ns = operands as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        for ch in ["[", "]", ",", "!"] {
            var searchStart = 0
            while searchStart < ns.length {
                let r = ns.range(of: ch, range: NSRange(location: searchStart, length: ns.length - searchStart))
                if r.location == NSNotFound { break }
                out.addAttribute(.foregroundColor, value: nsTextSecondary, range: r)
                searchStart = r.location + r.length
            }
        }

        if let regRegex = arm64RegRegex {
            for m in regRegex.matches(in: operands, range: fullRange) {
                out.addAttribute(.foregroundColor, value: nsRegIce, range: m.range)
            }
        }

        if let immRegex = arm64ImmRegex {
            for m in immRegex.matches(in: operands, range: fullRange) {
                out.addAttribute(.foregroundColor, value: nsImmMint, range: m.range)
            }
        }

        return out
    }

    static func mnemonicColor(flags: UInt32, mnemonic: String) -> NSColor {
        if (flags & 1) != 0 { return nsCallAmber }
        if (flags & 2) != 0 { return nsRetRose }
        if (flags & 4) != 0 { return nsBranchCoral }
        if (flags & 64) != 0 { return nsJniGold }
        if mnemonic.hasPrefix("st") { return nsMemWriteCyan }
        if mnemonic.hasPrefix("ld") { return nsMemReadViolet }
        return nsMnemonicDefault
    }
}

/// 0.5pt Retina 细分割线
struct InspectorHairline: View {
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle()
            .fill(InspectorTheme.hairline)
            .frame(
                width: axis == .vertical ? 0.5 : nil,
                height: axis == .horizontal ? 0.5 : nil
            )
    }
}

/// 统一暗色 Inspector 紧凑胶囊按钮样式（替代尺寸与风格割裂的默认 macOS .bordered / 亮蓝 Picker）
enum InspectorChipTone {
    case neutral
    case accent
}

struct InspectorChipButtonStyle: ButtonStyle {
    var tone: InspectorChipTone = .neutral
    var height: CGFloat = 20
    var horizontalPadding: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        InspectorChipButtonBody(
            configuration: configuration,
            tone: tone,
            height: height,
            horizontalPadding: horizontalPadding
        )
    }
}

private struct InspectorChipButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let tone: InspectorChipTone
    let height: CGFloat
    let horizontalPadding: CGFloat
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    private var activeHover: Bool {
        isEnabled && isHovered
    }

    private var fillColor: Color {
        switch tone {
        case .neutral:
            if configuration.isPressed { return Color.white.opacity(0.14) }
            if activeHover { return Color.white.opacity(0.105) }
            return Color.white.opacity(0.065)
        case .accent:
            if configuration.isPressed { return InspectorTheme.accentBlue.opacity(0.30) }
            if activeHover { return InspectorTheme.accentBlue.opacity(0.24) }
            return InspectorTheme.accentBlue.opacity(0.16)
        }
    }

    private var strokeColor: Color {
        switch tone {
        case .neutral:
            return Color.white.opacity(activeHover ? 0.17 : 0.10)
        case .accent:
            return InspectorTheme.accentBlue.opacity(activeHover ? 0.55 : 0.36)
        }
    }

    private var textColor: Color {
        switch tone {
        case .neutral:
            return InspectorTheme.textPrimary
        case .accent:
            return Color(red: 0.48, green: 0.76, blue: 1.0)
        }
    }

    var body: some View {
        configuration.label
            .font(.system(size: 10.5, weight: tone == .accent ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle(isEnabled ? textColor : InspectorTheme.textMuted)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(fillColor)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(strokeColor, lineWidth: 0.5)
                    )
            )
            .opacity(isEnabled ? 1.0 : 0.55)
            .scaleEffect(configuration.isPressed ? 0.965 : 1.0)
            .animation(MotionCurve.microHover, value: isHovered)
            .animation(MotionCurve.microHover, value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .onHover { isHovered = $0 }
    }
}

/// 与 `InspectorChipButtonStyle` 像素级对齐的暗色紧凑下拉芯片外观（配合 `Menu` + `.menuIndicator(.hidden)` 使用）
struct InspectorMenuChipLabel: View {
    let title: String
    var symbol: String = "chevron.down"
    var height: CGFloat = 20
    var horizontalPadding: CGFloat = 7
    var monospaced: Bool = false
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium, design: monospaced ? .monospaced : .default))
                .monospacedDigit()
                .foregroundStyle(InspectorTheme.textPrimary)
                .lineLimit(1)
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(InspectorTheme.textSecondary)
        }
        .padding(.horizontal, horizontalPadding)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(isHovered ? 0.105 : 0.065))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.white.opacity(isHovered ? 0.17 : 0.10), lineWidth: 0.5)
                )
        )
        .animation(MotionCurve.microHover, value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .onHover { isHovered = $0 }
    }
}

func formatHex(_ v: UInt64, pad: Int = 0) -> String {
    let raw = String(v, radix: 16, uppercase: false)
    if pad > raw.count {
        return "0x" + String(repeating: "0", count: pad - raw.count) + raw
    }
    return "0x" + raw
}
