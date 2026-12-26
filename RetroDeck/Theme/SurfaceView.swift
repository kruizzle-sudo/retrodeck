import SwiftUI

struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

/// Full-bleed chassis texture. Drawn once per size; ignores safe areas so the
/// material runs under the Duo's status column and bars.
struct SurfaceView: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Canvas { ctx, size in
            let full = Path(CGRect(origin: .zero, size: size))
            ctx.fill(full, with: .linearGradient(Gradient(colors: [theme.chassis.lighter(0.04), theme.chassisDark]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            var rng = SplitMix64(seed: 0xDEC0)
            switch theme.surface {
            case .brushedMetal:
                for _ in 0..<Int(size.height / 1.2) {
                    let y = rng.unit() * size.height
                    let x0 = rng.unit() * size.width * 0.4
                    let x1 = x0 + size.width * (0.3 + rng.unit() * 0.7)
                    var p = Path(); p.move(to: CGPoint(x: x0, y: y)); p.addLine(to: CGPoint(x: x1, y: y))
                    let light = rng.unit() > 0.5
                    ctx.stroke(p, with: .color((light ? Color.white : Color.black).opacity(0.02 + rng.unit() * 0.06)),
                               lineWidth: 0.5 + rng.unit() * 0.7)
                }
            case .wood:
                let lines = 90
                for i in 0..<lines {
                    let y0 = Double(i) / Double(lines) * size.height + rng.unit() * 6
                    let amp = 2 + rng.unit() * 7, freq = 0.004 + rng.unit() * 0.01, ph = rng.unit() * 6.28
                    var p = Path(); p.move(to: CGPoint(x: 0, y: y0))
                    var x = 0.0
                    while x <= size.width + 8 {
                        p.addLine(to: CGPoint(x: x, y: y0 + sin(x * freq + ph) * amp + sin(x * freq * 3.1 + ph) * amp * 0.3))
                        x += 8
                    }
                    ctx.stroke(p, with: .color(Color.black.opacity(0.04 + rng.unit() * 0.16)), lineWidth: 0.8 + rng.unit() * 2)
                }
            case .matte:
                for _ in 0..<Int(size.width * size.height / 900) {
                    let r = CGRect(x: rng.unit() * size.width, y: rng.unit() * size.height, width: 1.2, height: 1.2)
                    ctx.fill(Path(ellipseIn: r), with: .color((rng.unit() > 0.5 ? Color.white : .black).opacity(0.05)))
                }
                ctx.fill(full, with: .radialGradient(Gradient(colors: [.clear, .black.opacity(0.35)]),
                                                     center: CGPoint(x: size.width / 2, y: size.height / 2),
                                                     startRadius: min(size.width, size.height) * 0.35,
                                                     endRadius: max(size.width, size.height) * 0.8))
            case .lcdGrid:
                var grid = Path()
                var x = 0.0
                while x < size.width { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)); x += 3 }
                var y = 0.0
                while y < size.height { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)); y += 3 }
                ctx.stroke(grid, with: .color(theme.ink.opacity(0.07)), lineWidth: 0.5)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Recessed glass panel (VFD window, spectrum well).
    func recessed(_ theme: Theme, radius: CGFloat = 10) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(theme.panel)
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.black.opacity(0.65), .white.opacity(0.18)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
        )
    }

    /// Raised plate on the chassis.
    func plate(_ theme: Theme, radius: CGFloat = 14) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [theme.chassis.lighter(0.08), theme.chassisDark.opacity(0.9)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .black.opacity(0.35)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 5, y: 3)
        )
    }
}
