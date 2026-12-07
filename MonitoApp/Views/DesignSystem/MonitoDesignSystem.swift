import SwiftUI

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 6: (r, g, b, a) = (int >> 16, int >> 8 & 0xFF, int & 0xFF, 255)
        case 8: (r, g, b, a) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default: (r, g, b, a) = (37, 99, 235, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }

    static var monitoCanvasBackground: Color {
        Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.systemGroupedBackground
                : UIColor(red: 0.965, green: 0.969, blue: 0.976, alpha: 1.0) // #F6F7F9
        })
    }
}

public struct MonitoCardSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 22
    var isGlass: Bool = false

    public func body(content: Content) -> some View {
        content
            .background {
                if isGlass {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(colorScheme == .dark ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.white.opacity(0.92)))
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.05), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.045), radius: 10, x: 0, y: 3)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(colorScheme == .dark ? Color(.secondarySystemGroupedBackground) : Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.20 : 0.04), radius: 10, x: 0, y: 3)
                }
            }
    }
}

public extension View {
    func monitoCard(cornerRadius: CGFloat = 22, isGlass: Bool = false) -> some View {
        modifier(MonitoCardSurface(cornerRadius: cornerRadius, isGlass: isGlass))
    }

    func monitoPillGlass() -> some View {
        self
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.07), radius: 8, x: 0, y: 3)
    }
}

public struct FlagBadge: View {
    public let region: String
    public let style: FlagStyle
    public var size: CGFloat = 28

    public var body: some View {
        let emoji = Formatters.flagEmoji(for: region)
        Text(emoji)
            .font(.system(size: size * 0.72))
            .frame(width: size, height: size)
            .background(Color(.tertiarySystemFill))
            .clipShape(style == .circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 7, style: .continuous)))
    }
}

public struct OnlineStatusPill: View {
    public let isOnline: Bool
    public var isExpired: Bool = false

    public var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(pillColor)
                .frame(width: 6, height: 6)
            Text(labelText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(pillColor)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(pillColor.opacity(0.12), in: Capsule())
    }

    private var pillColor: Color {
        if isExpired { return .orange }
        return isOnline ? Color(hex: "#16A34A") : Color(hex: "#EF4444")
    }

    private var labelText: String {
        if isExpired { return "已过期" }
        return isOnline ? "在线" : "离线"
    }
}

public struct RingGaugeView: View {
    public let progress: Double // 0...1
    public let centerText: String
    public var tint: Color = Color(hex: "#10B981")
    public var lineWidth: CGFloat = 7

    public var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(centerText)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
        }
    }
}

public struct OSDistroBadge: View {
    public let osName: String

    public var body: some View {
        Image(systemName: iconName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(iconColor)
    }

    private var iconName: String {
        let lower = osName.lowercased()
        if lower.contains("win") { return "window.ceiling" }
        if lower.contains("mac") || lower.contains("darwin") { return "apple.logo" }
        if lower.contains("debian") { return "hurricane" }
        if lower.contains("ubuntu") { return "circle.dotted.circle" }
        return "server.rack"
    }

    private var iconColor: Color {
        let lower = osName.lowercased()
        if lower.contains("debian") { return Color(hex: "#D70A53") }
        if lower.contains("ubuntu") { return Color(hex: "#E95420") }
        if lower.contains("win") { return Color(hex: "#0EA5E9") }
        return .blue
    }
}
