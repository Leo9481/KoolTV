import SwiftUI

enum iOSTheme {
    static let canvas = Color(red: 0.055, green: 0.063, blue: 0.090)
    static let canvasTop = Color(red: 0.095, green: 0.105, blue: 0.155)
    static let surface = Color(red: 0.102, green: 0.114, blue: 0.157)
    static let surfaceElevated = Color(red: 0.145, green: 0.161, blue: 0.216)
    static let border = Color.white.opacity(0.10)
    static let accent = Color(red: 0.90, green: 0.22, blue: 0.31)
    static let gold = Color(red: 0.97, green: 0.74, blue: 0.24)

    static var background: some View {
        ZStack {
            canvas
            RadialGradient(
                colors: [canvasTop.opacity(0.85), canvas.opacity(0)],
                center: .topLeading,
                startRadius: 20,
                endRadius: 500
            )
            RadialGradient(
                colors: [accent.opacity(0.10), .clear],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 420
            )
        }
        .ignoresSafeArea()
    }

    private static let palette: [Color] = [
        Color(red: 0.86, green: 0.24, blue: 0.34),
        Color(red: 0.22, green: 0.52, blue: 0.92),
        Color(red: 0.16, green: 0.66, blue: 0.52),
        Color(red: 0.88, green: 0.52, blue: 0.18),
        Color(red: 0.55, green: 0.34, blue: 0.88),
        Color(red: 0.15, green: 0.62, blue: 0.76),
        Color(red: 0.78, green: 0.28, blue: 0.58),
        Color(red: 0.36, green: 0.44, blue: 0.88),
        Color(red: 0.44, green: 0.66, blue: 0.26),
        Color(red: 0.74, green: 0.46, blue: 0.26),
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
