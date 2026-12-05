import SwiftUI

enum Theme {
    static let canvas = Color(hex: 0xFCF8F5)
    static let surface = Color(hex: 0xF4E8E1)
    static let surfaceHigh = Color(hex: 0xFBF1EC)
    static let blush = Color(hex: 0xD4A99A)
    static let rose = Color(hex: 0xC4877A)
    static let cocoa = Color(hex: 0x7A4E45)
    static let ink = Color(hex: 0x4A2E28)
    static let champagne = Color(hex: 0xC9A96E)
    static let muted = Color(hex: 0x9C8178)

    static let observedBG = Color(hex: 0xE6ECD3)
    static let observedFG = Color(hex: 0x56652B)
    static let estimatedBG = Color(hex: 0xF8E7C3)
    static let estimatedFG = Color(hex: 0x87621E)
    static let undeterminedBG = Color(hex: 0xECE7E4)
    static let undeterminedFG = Color(hex: 0x6E6460)

    static let canvasGradient = LinearGradient(
        colors: [Color(hex: 0xFDF9F6), Color(hex: 0xF8EEE8)],
        startPoint: .top, endPoint: .bottom
    )
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

struct CardBackground: ViewModifier {
    var radius: CGFloat = 24
    func body(content: Content) -> some View {
        content
            .background(Theme.surfaceHigh, in: .rect(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.blush.opacity(0.18), lineWidth: 1))
            .shadow(color: Theme.cocoa.opacity(0.05), radius: 12, y: 6)
    }
}

extension View {
    func card(radius: CGFloat = 24) -> some View { modifier(CardBackground(radius: radius)) }

    func screenBackground() -> some View {
        background(Theme.canvasGradient.ignoresSafeArea())
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var enabled: Bool = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 17)
            .background(enabled ? Theme.rose : Theme.blush.opacity(0.5), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.85), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}
