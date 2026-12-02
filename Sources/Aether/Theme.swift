import AppKit
import SwiftUI

/// Aethers Markenfarben und wiederverwendbare Bausteine fürs Design.
enum Theme {
    static let violet = Color(red: 0x8B / 255, green: 0x5C / 255, blue: 0xF6 / 255)   // #8B5CF6
    static let deepViolet = Color(red: 0x4C / 255, green: 0x1D / 255, blue: 0x95 / 255) // #4C1D95
    static let glow = Color(red: 0xC4 / 255, green: 0xB5 / 255, blue: 0xFD / 255)      // #C4B5FD

    /// Diagonaler Marken-Verlauf (oben links hell → unten rechts dunkel).
    static let brandGradient = LinearGradient(
        colors: [violet, deepViolet], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Dezenter Hintergrund für Inhaltsflächen.
    static func canvas(_ scheme: ColorScheme) -> some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(
                colors: [violet.opacity(scheme == .dark ? 0.22 : 0.10), .clear],
                center: .topTrailing, startRadius: 20, endRadius: 700)
        }
        .ignoresSafeArea()
    }

    /// Schrift für Überschriften: SF Pro Rounded.
    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// Logo oben in der Seitenleiste: Schriftzug „Aether“ auf dem lila Verlauf.
struct BrandHeader: View {
    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Theme.brandGradient)
                    .frame(width: 34, height: 34)
                    .shadow(color: Theme.violet.opacity(0.6), radius: 8, y: 2)
                Image(systemName: "sparkle")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(.white)
            }
            Text("Aether")
                .font(Theme.rounded(22, .heavy))
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
    }
}

/// Karte mit Material-Hintergrund und feinem Rand.
struct CardBackground: ViewModifier {
    var cornerRadius: CGFloat = 16
    var highlighted = false

    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(highlighted ? Theme.violet.opacity(0.8) : Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

extension View {
    func card(cornerRadius: CGFloat = 16, highlighted: Bool = false) -> some View {
        modifier(CardBackground(cornerRadius: cornerRadius, highlighted: highlighted))
    }
}

/// Großer Knopf im Markenstil.
struct BrandButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 14, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 12 : 18)
            .padding(.vertical, compact ? 6 : 9)
            .background(Theme.brandGradient, in: Capsule())
            .shadow(color: Theme.violet.opacity(configuration.isPressed ? 0.2 : 0.45), radius: 8, y: 3)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// Kleines Etikett („Läuft“, „Lädt“, …).
struct StatusPill: View {
    let text: String
    var color: Color = .green
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) } else { Circle().fill(color).frame(width: 6, height: 6) }
            Text(text)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.5), lineWidth: 1))
    }
}

/// Freier Speicherplatz als Etikett.
struct DiskSpacePill: View {
    let bytes: Int64

    var body: some View {
        let low = bytes < 15_000_000_000
        Label("\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) frei", systemImage: "internaldrive")
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(low ? .orange : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .help("Spiele brauchen oft viel Platz. Steam lädt sie in die Steam-Flasche.")
    }
}
