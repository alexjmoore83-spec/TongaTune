import SwiftUI

/// Accurate Flag of the Kingdom of Tonga (crimson field, white canton, centered red Greek cross).
struct TongaFlagView: View {
    var width: CGFloat = 24
    var height: CGFloat = 15

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            let red = Color(red: 0.76, green: 0.0, blue: 0.0)
            ctx.fill(Path(rect), with: .color(red))

            // White canton (approx 5/12 width, 1/2 height)
            let cantonW = size.width * 0.46
            let cantonH = size.height * 0.54
            let canton = CGRect(x: 0, y: 0, width: cantonW, height: cantonH)
            ctx.fill(Path(canton), with: .color(.white))

            // Red couped Greek cross centered inside the canton
            let crossSize = min(cantonW, cantonH) * 0.68
            let armThick = crossSize * 0.34
            let cx = cantonW / 2.0
            let cy = cantonH / 2.0
            let horiz = CGRect(x: cx - crossSize / 2.0, y: cy - armThick / 2.0, width: crossSize, height: armThick)
            let vert = CGRect(x: cx - armThick / 2.0, y: cy - crossSize / 2.0, width: armThick, height: crossSize)
            ctx.fill(Path(horiz), with: .color(red))
            ctx.fill(Path(vert), with: .color(red))
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
}

/// Compact holographic map of the Kingdom of Tonga rendered from real island-group coordinates.
struct TongaMapView: View {
    let isStreaming: Bool
    let activeStationName: String?
    let palette: SciFiPalette

    @State private var pulse = false

    // Real lat/lon bounds covering Tongatapu/'Eua -> Ha'apai -> Vava'u -> Niuas
    private let minLat = -21.7
    private let maxLat = -15.2
    private let minLon = -176.0
    private let maxLon = -173.3

    private func project(lat: Double, lon: Double, in size: CGSize) -> CGPoint {
        let padX: CGFloat = 14
        let padY: CGFloat = 10
        let w = max(1, size.width - padX * 2)
        let h = max(1, size.height - padY * 2)
        let nx = (lon - minLon) / (maxLon - minLon)
        let ny = 1.0 - (lat - minLat) / (maxLat - minLat)
        return CGPoint(x: padX + CGFloat(nx) * w, y: padY + CGFloat(ny) * h)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TongaFlagView(width: 20, height: 12.5)
                Text("KINGDOM OF TONGA")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .tracking(1.0)
                    .foregroundStyle(palette.neonCyan)
                Spacer()
                Text("21.1°S 175.2°W")
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            ZStack {
                Canvas { ctx, size in
                    // Subtle ocean grid
                    var grid = Path()
                    for i in 1...4 {
                        let y = size.height * CGFloat(i) / 5.0
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    for i in 1...5 {
                        let x = size.width * CGFloat(i) / 6.0
                        grid.move(to: CGPoint(x: x, y: 0))
                        grid.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    ctx.stroke(
                        grid,
                        with: .color(palette.neonCyan.opacity(palette.isDark ? 0.12 : 0.16)),
                        lineWidth: 0.5
                    )

                    // Tonga archipelago relay arc (Tongatapu -> Ha'apai -> Vava'u -> Niuatoputapu)
                    let nukualofa = project(lat: -21.14, lon: -175.20, in: size)
                    let eua = project(lat: -21.38, lon: -174.93, in: size)
                    let haapai = project(lat: -19.80, lon: -174.35, in: size)
                    let vavau = project(lat: -18.65, lon: -173.98, in: size)
                    let niuatoputapu = project(lat: -15.96, lon: -173.76, in: size)
                    let niuafoou = project(lat: -15.60, lon: -175.63, in: size)

                    var chain = Path()
                    chain.move(to: nukualofa)
                    chain.addLine(to: haapai)
                    chain.addLine(to: vavau)
                    chain.addLine(to: niuatoputapu)
                    ctx.stroke(
                        chain,
                        with: .linearGradient(
                            Gradient(colors: [palette.neonMagenta.opacity(0.65), palette.neonCyan.opacity(0.65)]),
                            startPoint: nukualofa,
                            endPoint: niuatoputapu
                        ),
                        style: StrokeStyle(lineWidth: 1.1, dash: [3, 3])
                    )

                    // Tongatapu crescent polygon
                    let tongatapuPts = [
                        project(lat: -21.10, lon: -175.34, in: size),
                        project(lat: -21.13, lon: -175.20, in: size),
                        project(lat: -21.16, lon: -175.06, in: size),
                        project(lat: -21.25, lon: -175.07, in: size),
                        project(lat: -21.23, lon: -175.24, in: size),
                        project(lat: -21.16, lon: -175.35, in: size),
                    ]
                    var tpPath = Path()
                    tpPath.addLines(tongatapuPts)
                    tpPath.closeSubpath()
                    ctx.fill(tpPath, with: .color(palette.neonCyan.opacity(0.35)))
                    ctx.stroke(tpPath, with: .color(palette.neonCyan), lineWidth: 1.2)

                    // 'Eua island
                    let euaRect = CGRect(x: eua.x - 3, y: eua.y - 4.5, width: 6, height: 9)
                    ctx.fill(Path(ellipseIn: euaRect), with: .color(palette.neonCyan.opacity(0.55)))

                    // Ha'apai cluster
                    for (dy, dx, r) in [(-4.0, 1.0, 2.6), (0.0, 0.0, 3.2), (4.0, -2.0, 2.2), (7.0, -3.5, 2.0)] {
                        let p = CGPoint(x: haapai.x + dx, y: haapai.y + dy)
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                            with: .color(palette.neonCyan.opacity(0.75))
                        )
                    }

                    // Vava'u cluster
                    let vvPts = [
                        CGPoint(x: vavau.x - 5, y: vavau.y - 3),
                        CGPoint(x: vavau.x + 5, y: vavau.y - 4),
                        CGPoint(x: vavau.x + 3, y: vavau.y + 4),
                        CGPoint(x: vavau.x - 4, y: vavau.y + 3),
                    ]
                    var vvPath = Path()
                    vvPath.addLines(vvPts)
                    vvPath.closeSubpath()
                    ctx.fill(vvPath, with: .color(palette.neonCyan.opacity(0.45)))
                    ctx.stroke(vvPath, with: .color(palette.neonCyan), lineWidth: 1.0)

                    // Niuas
                    for p in [niuatoputapu, niuafoou] {
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)),
                            with: .color(palette.neonCyan.opacity(0.8))
                        )
                    }

                    // Labels
                    func drawLabel(_ text: String, at pt: CGPoint, dx: CGFloat = 8, dy: CGFloat = -4, highlight: Bool = false) {
                        let resolved = ctx.resolve(
                            Text(text)
                                .font(.system(size: 8.5, weight: highlight ? .bold : .medium, design: .monospaced))
                                .foregroundStyle(highlight ? palette.neonMagenta : .secondary)
                        )
                        ctx.draw(resolved, at: CGPoint(x: pt.x + dx, y: pt.y + dy), anchor: .leading)
                    }

                    drawLabel("Niuas", at: niuatoputapu, dx: 7, dy: 0)
                    drawLabel("Vava'u", at: vavau, dx: 8, dy: 0)
                    drawLabel("Ha'apai", at: haapai, dx: 7, dy: 0)
                    drawLabel("Nuku'alofa", at: nukualofa, dx: -58, dy: -9, highlight: true)
                    drawLabel("'Eua", at: eua, dx: 6, dy: 2)
                }

                // Pulsing Nuku'alofa broadcast beacon overlay
                GeometryReader { geo in
                    let nuk = project(lat: -21.14, lon: -175.20, in: geo.size)
                    ZStack {
                        if isStreaming {
                            Circle()
                                .stroke(palette.neonMagenta.opacity(pulse ? 0.0 : 0.75), lineWidth: 1.5)
                                .frame(width: pulse ? 24 : 8, height: pulse ? 24 : 8)
                                .animation(.easeOut(duration: 1.5).repeatForever(autoreverses: false), value: pulse)
                        }
                        Circle()
                            .fill(isStreaming ? palette.neonMagenta : palette.neonCyan)
                            .frame(width: 6, height: 6)
                            .shadow(color: isStreaming ? palette.neonMagenta : palette.neonCyan, radius: 5)
                    }
                    .position(nuk)
                    .onAppear { pulse = true }
                }
            }
            .frame(height: 112)
            .background(Color.primary.opacity(palette.isDark ? 0.06 : 0.04))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(palette.neonCyan.opacity(0.24), lineWidth: 0.8)
            )
        }
        .padding(10)
        .background(Color.primary.opacity(palette.isDark ? 0.04 : 0.03))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(palette.neonCyan.opacity(0.2), lineWidth: 0.7)
        )
    }
}
