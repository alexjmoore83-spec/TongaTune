import SwiftUI

enum UIThemeMode: String, CaseIterable, Identifiable {
    case system
    case dark
    case light

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "Auto"
        case .dark: "Cyber Dark"
        case .light: "Cryo Light"
        }
    }

    var icon: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .dark: "moon.stars.fill"
        case .light: "sun.max.fill"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

struct SciFiPalette {
    let isDark: Bool

    var neonCyan: Color {
        isDark
            ? Color(red: 0.0, green: 0.94, blue: 1.0)
            : Color(red: 0.0, green: 0.58, blue: 0.85)
    }

    var neonMagenta: Color {
        isDark
            ? Color(red: 1.0, green: 0.22, blue: 0.88)
            : Color(red: 0.68, green: 0.14, blue: 0.78)
    }

    var neonEmerald: Color {
        isDark
            ? Color(red: 0.12, green: 0.98, blue: 0.68)
            : Color(red: 0.04, green: 0.62, blue: 0.45)
    }

    var bgTop: Color {
        isDark
            ? Color(red: 0.03, green: 0.04, blue: 0.09)
            : Color(red: 0.92, green: 0.96, blue: 1.0)
    }

    var bgBottom: Color {
        isDark
            ? Color(red: 0.06, green: 0.03, blue: 0.13)
            : Color(red: 0.96, green: 0.93, blue: 0.99)
    }

    var panelFill: Color {
        isDark
            ? Color(red: 0.07, green: 0.10, blue: 0.18).opacity(0.62)
            : Color.white.opacity(0.64)
    }

    var cardFill: Color {
        isDark
            ? Color(red: 0.09, green: 0.13, blue: 0.23).opacity(0.72)
            : Color.white.opacity(0.78)
    }

    var borderGradient: LinearGradient {
        LinearGradient(
            colors: [
                neonCyan.opacity(isDark ? 0.58 : 0.42),
                neonMagenta.opacity(isDark ? 0.44 : 0.28),
                neonCyan.opacity(isDark ? 0.22 : 0.16),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var accentGradient: LinearGradient {
        LinearGradient(
            colors: [neonCyan, Color(red: 0.35, green: 0.45, blue: 1.0), neonMagenta],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

struct NeonGlassBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = SciFiPalette(isDark: scheme == .dark)
        ZStack {
            LinearGradient(
                colors: [p.bgTop, p.bgBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Ambient radial nebula glows
            Circle()
                .fill(p.neonCyan.opacity(p.isDark ? 0.14 : 0.18))
                .frame(width: 520, height: 520)
                .blur(radius: 110)
                .offset(x: -260, y: -220)

            Circle()
                .fill(p.neonMagenta.opacity(p.isDark ? 0.12 : 0.14))
                .frame(width: 540, height: 540)
                .blur(radius: 120)
                .offset(x: 320, y: 240)

            // Subtle holographic scanline grid
            Canvas { ctx, size in
                let step: CGFloat = 32
                var path = Path()
                var x: CGFloat = 0
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    x += step
                }
                var y: CGFloat = 0
                while y < size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    y += step
                }
                ctx.stroke(
                    path,
                    with: .color(p.neonCyan.opacity(p.isDark ? 0.04 : 0.05)),
                    lineWidth: 0.5
                )
            }
        }
        .ignoresSafeArea()
    }
}

struct NeonGlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 16
    var highlight: Bool = false

    func body(content: Content) -> some View {
        let p = SciFiPalette(isDark: scheme == .dark)
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(p.isDark ? .ultraThinMaterial : .regularMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(highlight ? p.cardFill : p.panelFill)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(p.borderGradient, lineWidth: highlight ? 1.4 : 0.9)
            )
            .shadow(
                color: (highlight ? p.neonCyan : .black).opacity(p.isDark ? (highlight ? 0.22 : 0.35) : (highlight ? 0.16 : 0.08)),
                radius: highlight ? 18 : 10,
                x: 0,
                y: 4
            )
    }
}

extension View {
    func neonGlassCard(cornerRadius: CGFloat = 16, highlight: Bool = false) -> some View {
        modifier(NeonGlassCardModifier(cornerRadius: cornerRadius, highlight: highlight))
    }
}
