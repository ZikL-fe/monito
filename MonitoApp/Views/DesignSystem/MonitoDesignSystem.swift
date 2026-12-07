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

    static var monitoCardBackground: Color {
        Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.secondarySystemGroupedBackground
                : UIColor.white
        })
    }
}

public struct MonitoGradientPalette: Sendable {
    public let topLeading: Color
    public let bottomTrailing: Color
    public let border: Color

    public static let palettes: [MonitoGradientPalette] = [
        // 1. Slate Navy (IMG_0145 card 1)
        MonitoGradientPalette(
            topLeading: Color(hex: "#1E2738"),
            bottomTrailing: Color(hex: "#131926"),
            border: Color.white.opacity(0.11)
        ),
        // 2. Deep Indigo (IMG_0145 card 2)
        MonitoGradientPalette(
            topLeading: Color(hex: "#27246C"),
            bottomTrailing: Color(hex: "#1A174C"),
            border: Color.white.opacity(0.14)
        ),
        // 3. Forest Emerald (IMG_0145 card 3)
        MonitoGradientPalette(
            topLeading: Color(hex: "#27614B"),
            bottomTrailing: Color(hex: "#1A4636"),
            border: Color.white.opacity(0.14)
        ),
        // 4. Royal Purple (IMG_0145 card 4)
        MonitoGradientPalette(
            topLeading: Color(hex: "#67267D"),
            bottomTrailing: Color(hex: "#4A185B"),
            border: Color.white.opacity(0.15)
        ),
        // 5. Ocean Cobalt
        MonitoGradientPalette(
            topLeading: Color(hex: "#1E4268"),
            bottomTrailing: Color(hex: "#132B47"),
            border: Color.white.opacity(0.13)
        ),
        // 6. Midnight Plum
        MonitoGradientPalette(
            topLeading: Color(hex: "#4C244E"),
            bottomTrailing: Color(hex: "#311635"),
            border: Color.white.opacity(0.13)
        )
    ]

    public static func palette(forIndex index: Int) -> MonitoGradientPalette {
        palettes[abs(index) % palettes.count]
    }
}

public struct MonitoBrandLogoView: View {
    public init() {}

    public var body: some View {
        HStack(alignment: .center, spacing: 1.5) {
            Text("M")
                .font(.system(size: 28, weight: .black, design: .rounded))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color(hex: "#3B82F6"), Color(hex: "#6366F1"), Color(hex: "#8B5CF6")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            VStack(alignment: .leading, spacing: -3) {
                Text("on")
                Text("ito")
            }
            .font(.system(size: 13.5, weight: .heavy, design: .rounded))
            .foregroundStyle(.primary)
            .fixedSize()
        }
        .fixedSize()
    }
}

public struct SkeletonShimmerPill: View {
    public var width: CGFloat? = nil
    public var height: CGFloat = 13
    public var isDarkSurface: Bool = true
    @State private var isAnimating = false

    public init(width: CGFloat? = nil, height: CGFloat = 13, isDarkSurface: Bool = true) {
        self.width = width
        self.height = height
        self.isDarkSurface = isDarkSurface
    }

    public var body: some View {
        Capsule()
            .fill(
                isDarkSurface
                    ? Color.white.opacity(isAnimating ? 0.22 : 0.11)
                    : Color.primary.opacity(isAnimating ? 0.13 : 0.06)
            )
            .frame(width: width, height: height)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                    isAnimating = true
                }
            }
    }
}

public struct SettingsIconBadge: View {
    public let systemName: String
    public let tint: Color
    public var badgeText: String? = nil

    public init(systemName: String, tint: Color, badgeText: String? = nil) {
        self.systemName = systemName
        self.tint = tint
        self.badgeText = badgeText
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(0.13))
                .frame(width: 32, height: 32)
            if let badgeText {
                Text(badgeText)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
            } else {
                Image(systemName: systemName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .fixedSize()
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
        modifier(MonitoLiquidGlassCapsuleModifier(shadowRadius: 10, shadowY: 3))
    }

    func monitoLiquidGlassCapsule() -> some View {
        modifier(MonitoLiquidGlassCapsuleModifier(shadowRadius: 18, shadowY: 8))
    }
}

public struct MonitoLiquidGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var shadowRadius: CGFloat = 18
    var shadowY: CGFloat = 8

    public func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Capsule()
                        .fill(.ultraThinMaterial)

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: colorScheme == .dark
                                    ? [Color.white.opacity(0.16), Color.white.opacity(0.03), Color.white.opacity(0.09)]
                                    : [Color.white.opacity(0.45), Color.white.opacity(0.06), Color.white.opacity(0.22)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
            }
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [Color.white.opacity(0.42), Color.white.opacity(0.10), Color.white.opacity(0.24)]
                                : [Color.white.opacity(0.92), Color.white.opacity(0.26), Color.white.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.44 : 0.14), radius: shadowRadius, x: 0, y: shadowY)
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05), radius: 4, x: 0, y: 2)
    }
}

public struct MonitoFloatingTabItem<Tab: Hashable>: Identifiable {
    public let id: Tab
    public let title: String
    public let systemImage: String
    public let activeImage: String

    public init(id: Tab, title: String, systemImage: String, activeImage: String? = nil) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.activeImage = activeImage ?? systemImage
    }
}

public struct MonitoFloatingTabBar<Tab: Hashable>: View {
    public let items: [MonitoFloatingTabItem<Tab>]
    @Binding public var selection: Tab
    public var compact: Bool

    @Namespace private var glassNamespace
    @Environment(\.colorScheme) private var colorScheme

    public init(
        items: [MonitoFloatingTabItem<Tab>],
        selection: Binding<Tab>,
        compact: Bool = false
    ) {
        self.items = items
        self._selection = selection
        self.compact = compact
    }

    public var body: some View {
        HStack(spacing: compact ? 2 : 4) {
            ForEach(items) { item in
                let isActive = selection == item.id
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                        selection = item.id
                    }
                } label: {
                    VStack(spacing: 2.5) {
                        Image(systemName: isActive ? item.activeImage : item.systemImage)
                            .font(.system(size: compact ? 14.5 : 16.5, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: compact ? 10.5 : 11, weight: isActive ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(isActive ? Color(hex: "#2563EB") : Color.primary.opacity(0.68))
                    .padding(.horizontal, compact ? 13 : 25)
                    .padding(.vertical, compact ? 7 : 7.5)
                    .background {
                        if isActive {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: colorScheme == .dark
                                            ? [Color.white.opacity(0.22), Color.white.opacity(0.10)]
                                            : [Color.white.opacity(0.62), Color.white.opacity(0.32)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: colorScheme == .dark
                                                    ? [Color.white.opacity(0.36), Color.white.opacity(0.06)]
                                                    : [Color.white.opacity(0.86), Color.white.opacity(0.14)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.8
                                        )
                                )
                                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06), radius: 5, x: 0, y: 2)
                                .matchedGeometryEffect(id: "monitoLiquidGlassActiveLens", in: glassNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4.5)
        .monitoLiquidGlassCapsule()
    }
}

public struct FlagBadge: View {
    public let region: String
    public let style: FlagStyle
    public var size: CGFloat = 28

    public var body: some View {
        let emoji = Formatters.flagEmoji(for: region)
        let width = style == .square ? size * 1.22 : size
        let height = style == .square ? size * 0.86 : size
        Text(emoji)
            .font(.system(size: size * (style == .square ? 0.78 : 0.72)))
            .frame(width: width, height: height)
            .background(Color.primary.opacity(0.06))
            .clipShape(style == .circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 5, style: .continuous)))
            .fixedSize()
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
