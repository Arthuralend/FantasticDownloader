import SwiftUI

enum Theme {
    static let space = Color(red: 0.016, green: 0.012, blue: 0.045)
    static let deep = Color(red: 0.05, green: 0.03, blue: 0.12)
    static let violet = Color(red: 0.55, green: 0.32, blue: 1.00)
    static let magenta = Color(red: 0.98, green: 0.30, blue: 0.78)
    static let cyan = Color(red: 0.25, green: 0.90, blue: 1.00)
    static let amber = Color(red: 1.00, green: 0.66, blue: 0.30)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.6)
    static let stroke = Color.white.opacity(0.12)

    static let neon = LinearGradient(colors: [cyan, violet, magenta], startPoint: .leading, endPoint: .trailing)
    static let disk = AngularGradient(colors: [cyan, violet, magenta, amber, magenta, violet, cyan], center: .center)

    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy, design: .rounded).width(.expanded)
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// Стеклянная панель с тонкой неоновой обводкой.
struct GlassPanel: ViewModifier {
    var cornerRadius: CGFloat = 22
    var glow: Color = Theme.violet

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(0.07), .clear],
                                                 startPoint: .top, endPoint: .bottom))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.28), glow.opacity(0.25), Color.white.opacity(0.05)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            }
            .shadow(color: glow.opacity(0.18), radius: 24, y: 8)
    }
}

extension View {
    func glassPanel(cornerRadius: CGFloat = 22, glow: Color = Theme.violet) -> some View {
        modifier(GlassPanel(cornerRadius: cornerRadius, glow: glow))
    }
}

/// Кнопка с неоновым градиентом и свечением.
struct NeonButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 14 : 16, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 14 : 22)
            .padding(.vertical, compact ? 9 : 14)
            .background {
                Capsule().fill(Theme.neon)
                    .overlay(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.15 : 0)))
            }
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            .shadow(color: Theme.violet.opacity(0.6), radius: configuration.isPressed ? 6 : 16)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Круглая «стеклянная» иконка-кнопка.
struct OrbButtonStyle: ButtonStyle {
    var size: CGFloat = 40

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: size, height: size)
            .background(Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
            .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
