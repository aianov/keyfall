import SwiftUI

enum Theme {
    static let right = Color(red: 0.22, green: 0.85, blue: 0.77)
    static let left = Color(red: 1.0, green: 0.62, blue: 0.26)
    static let user = Color(red: 0.48, green: 0.64, blue: 1.0)
    static let wrong = Color(red: 1.0, green: 0.30, blue: 0.37)
    static let good = Color(red: 0.36, green: 0.89, blue: 0.49)
    static let accent = right
    static let bg = Color(red: 0.043, green: 0.051, blue: 0.071)
    static let bg2 = Color(red: 0.07, green: 0.08, blue: 0.11)

    static func hand(_ h: Int) -> Color { h == 0 ? right : left }

    static func cover(_ hue: Double) -> [Color] {
        let h = hue.truncatingRemainder(dividingBy: 1)
        return [
            Color(hue: h, saturation: 0.75, brightness: 0.55),
            Color(hue: (h + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.35),
            Color(hue: (h + 0.55).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.45),
            Color(hue: (h + 0.9).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.25),
            Color(hue: (h + 0.15).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.6),
            Color(hue: (h + 0.6).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.2),
            Color(hue: (h + 0.3).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.3),
            Color(hue: h, saturation: 0.8, brightness: 0.18),
            Color(hue: (h + 0.45).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.4),
        ]
    }
}

struct AppBackground: View {
    var body: some View {
        ZStack {
            Theme.bg
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.6, 0.45], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: [
                Color(red: 0.05, green: 0.16, blue: 0.17), Theme.bg, Color(red: 0.12, green: 0.07, blue: 0.18),
                Theme.bg, Color(red: 0.06, green: 0.07, blue: 0.1), Theme.bg,
                Color(red: 0.14, green: 0.09, blue: 0.04), Theme.bg, Color(red: 0.04, green: 0.1, blue: 0.16),
            ])
            .opacity(0.9)
        }
        .ignoresSafeArea()
    }
}

extension Double {
    var minutesText: String {
        let m = Int((self / 60).rounded())
        if m < 1 { return "0 мин" }
        if m < 60 { return "\(m) мин" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) ч" : "\(h) ч \(r) мин"
    }

    var clockText: String {
        let s = Int(self.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    var percentText: String { "\(Int((self * 100).rounded()))%" }
}

/// Round glass icon button used across the app.
struct GlassIconButton: View {
    let symbol: String
    var active = false
    var tint: Color = Theme.accent
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(active ? Color.black.opacity(0.85) : .white)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(active ? .regular.tint(tint).interactive() : .regular.interactive(), in: Circle())
    }
}

/// Russian word form for a count: 1 песня, 2 песни, 5 песен.
func ruCount(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    let a = abs(n) % 10, b = abs(n) % 100
    if a == 1 && b != 11 { return one }
    if (2...4).contains(a) && !(12...14).contains(b) { return few }
    return many
}
