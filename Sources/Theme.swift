import SwiftUI

enum Theme {
    static let canvas = Color(red: 0.055, green: 0.063, blue: 0.090)
    static let canvasTop = Color(red: 0.095, green: 0.105, blue: 0.155)
    static let surface = Color(red: 0.102, green: 0.114, blue: 0.157)
    static let surfaceElevated = Color(red: 0.145, green: 0.161, blue: 0.216)
    static let border = Color.white.opacity(0.09)
    static let accent = Color(red: 0.90, green: 0.22, blue: 0.31)
    static let gold = Color(red: 0.97, green: 0.74, blue: 0.24)

    static var background: some View {
        ZStack {
            canvas
            RadialGradient(
                colors: [canvasTop.opacity(0.9), canvas.opacity(0)],
                center: .topLeading,
                startRadius: 40,
                endRadius: 900
            )
            RadialGradient(
                colors: [accent.opacity(0.10), .clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 700
            )
        }
        .ignoresSafeArea()
    }

    private static let palette: [Color] = [
        Color(red: 0.86, green: 0.24, blue: 0.34), // Crimson
        Color(red: 0.22, green: 0.52, blue: 0.92), // Sapphire
        Color(red: 0.16, green: 0.66, blue: 0.52), // Emerald
        Color(red: 0.88, green: 0.52, blue: 0.18), // Amber
        Color(red: 0.55, green: 0.34, blue: 0.88), // Violet
        Color(red: 0.15, green: 0.62, blue: 0.76), // Teal
        Color(red: 0.78, green: 0.28, blue: 0.58), // Rose
        Color(red: 0.36, green: 0.44, blue: 0.88), // Indigo
        Color(red: 0.44, green: 0.66, blue: 0.26), // Moss
        Color(red: 0.74, green: 0.46, blue: 0.26), // Bronze
    ]

    static func accentColor(for channel: Channel) -> Color {
        var hash: UInt64 = 5381
        for byte in channel.name.lowercased().utf8 {
            hash = ((hash &<< 5) &+ hash) &+ UInt64(byte)
        }
        return palette[Int(hash % UInt64(palette.count))]
    }

    static func monogram(for name: String) -> String {
        let cleaned = name
            .replacingOccurrences(of: #"\s*\([^)]*\)\s*"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let words = cleaned.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard let first = words.first, !first.isEmpty else {
            return String(name.prefix(2)).uppercased()
        }
        if first.allSatisfy(\.isNumber) {
            return String(first.prefix(2))
        }
        if words.count >= 2, let second = words.dropFirst().first, let a = first.first, let b = second.first {
            return "\(a)\(b)".uppercased()
        }
        return String(first.prefix(2)).uppercased()
    }
}

struct PosterCardButtonStyle: ButtonStyle {
    let accent: Color

    func makeBody(configuration: Configuration) -> some View {
        PosterCardBody(configuration: configuration, accent: accent)
    }

    private struct PosterCardBody: View {
        @Environment(\.isFocused) private var isFocused
        let configuration: Configuration
        let accent: Color

        var body: some View {
            configuration.label
                .background(
                    ZStack {
                        LinearGradient(
                            colors: [
                                accent.opacity(isFocused ? 0.42 : 0.24),
                                Theme.surface,
                                Theme.canvas.opacity(0.95)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        LinearGradient(
                            colors: [Color.white.opacity(isFocused ? 0.14 : 0.05), .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            isFocused ? Color.white.opacity(0.92) : Color.white.opacity(0.10),
                            lineWidth: isFocused ? 3.5 : 1
                        )
                )
                .shadow(
                    color: isFocused ? accent.opacity(0.55) : Color.black.opacity(0.35),
                    radius: isFocused ? 24 : 8,
                    x: 0,
                    y: isFocused ? 14 : 5
                )
                .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.06 : 1.0))
                .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isFocused)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

struct SidebarButtonStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        SidebarBody(configuration: configuration, selected: selected)
    }

    private struct SidebarBody: View {
        @Environment(\.isFocused) private var isFocused
        let configuration: Configuration
        let selected: Bool

        var body: some View {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(selected ? Theme.accent : Color.clear)
                    .frame(width: 4, height: 24)
                configuration.label
                    .foregroundStyle(isFocused ? Color.black : (selected ? Color.white : Color.white.opacity(0.82)))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        isFocused
                            ? Color.white
                            : (selected ? Theme.surfaceElevated : Color.white.opacity(0.04))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.white : (selected ? Theme.accent.opacity(0.45) : Theme.border),
                        lineWidth: 1
                    )
            )
            .shadow(color: isFocused ? Color.white.opacity(0.22) : .clear, radius: 14, y: 6)
            .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.04 : 1.0))
            .animation(.spring(response: 0.22, dampingFraction: 0.80), value: isFocused)
        }
    }
}

struct ActionPillButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        ActionPillBody(configuration: configuration, prominent: prominent, destructive: destructive)
    }

    private struct ActionPillBody: View {
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let prominent: Bool
        let destructive: Bool

        var body: some View {
            let baseFill: Color = destructive
                ? Color.red.opacity(0.24)
                : (prominent ? Theme.accent : Theme.surfaceElevated)

            configuration.label
                .font(.headline)
                .foregroundStyle(
                    !isEnabled
                        ? Color.white.opacity(0.35)
                        : (isFocused ? Color.black : Color.white)
                )
                .padding(.horizontal, 26)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isFocused ? Color.white : baseFill.opacity(isEnabled ? 1 : 0.45))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isFocused
                                ? Color.white
                                : (destructive ? Color.red.opacity(0.5) : Theme.border),
                            lineWidth: 1
                        )
                )
                .shadow(color: isFocused ? Color.white.opacity(0.25) : .clear, radius: 14, y: 6)
                .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.05 : 1.0))
                .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isFocused)
        }
    }
}
