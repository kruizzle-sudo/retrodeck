import SwiftUI

/// Spin-up / spin-down inertia for the platter. Reference type so it can be stepped from a TimelineView.
final class Spinner {
    private(set) var angle = 0.0      // degrees
    private(set) var velocity = 0.0   // degrees / second
    private var last: Date?

    func step(now: Date, target: Double) -> Double {
        if let last {
            let dt = min(max(now.timeIntervalSince(last), 0), 0.1)
            let rate = target > velocity ? 2.4 : 1.1
            velocity += (target - velocity) * (1 - exp(-dt * rate))
            if target == 0, velocity < 0.5 { velocity = 0 }
            angle = (angle + velocity * dt).truncatingRemainder(dividingBy: 360)
        }
        last = now
        return angle
    }
}

/// Turntable: platter, rotating record with album art label, and a tonearm that tracks playback progress.
struct PlatterView: View {
    var track: Track?
    var spinning: Bool
    var armDown: Bool
    var reactive: Bool = true
    var progress: (Date) -> Double = { _ in 0 }

    @EnvironmentObject private var spectrum: SpectrumEngine
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme
    @State private var spinner = Spinner()
    @State private var settled = true

    /// 33⅓ rpm
    private static let rpmDegreesPerSecond = 200.0

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            TimelineView(.animation(paused: !spinning && settled)) { tl in
                let angle = spinner.step(now: tl.date, target: spinning ? Self.rpmDegreesPerSecond : 0)
                let kick = reactive && spinning ? Double(spectrum.frame(at: tl.date, playback: player.state).kick) : 0
                let _ = settleIfNeeded()
                ZStack(alignment: .topLeading) {
                    // Turntable body
                    Circle()
                        .fill(theme.platter)
                        .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1.5))
                        .overlay(StrobeRing(theme: theme).equatable())
                        .frame(width: s * 0.92, height: s * 0.92)
                        .shadow(color: .black.opacity(0.45), radius: 8, y: 5)
                        .position(x: s * 0.46, y: s * 0.54)

                    // Record + label
                    Record(theme: theme, artwork: track?.artwork, seed: track?.uri ?? "")
                        .frame(width: s * 0.84, height: s * 0.84)
                        .rotationEffect(.degrees(angle))
                        .scaleEffect(1 + 0.012 * kick)
                        .position(x: s * 0.46, y: s * 0.54)

                    // Tonearm: ~17° at the outer groove to ~40° at the run-out groove
                    let p = min(max(progress(tl.date), 0), 1)
                    Tonearm(theme: theme, lifted: !armDown)
                        .frame(width: s, height: s)
                        .rotationEffect(.degrees(armDown ? 17 + 23 * p : 0), anchor: UnitPoint(x: 0.94, y: 0.06))
                        .animation(.easeInOut(duration: 0.9), value: armDown)
                }
                .frame(width: s, height: s)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .onChange(of: spinning) { _, now in if now { settled = false } }
        .onAppear { settled = !spinning }
        .accessibilityLabel(spinning ? "Record spinning" : "Record stopped")
    }

    private func settleIfNeeded() {
        if !spinning, spinner.velocity == 0, !settled {
            DispatchQueue.main.async { settled = true }
        }
    }
}

private struct StrobeRing: View, Equatable {
    let theme: Theme
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = size.width / 2 - size.width * 0.018
            for i in 0..<96 {
                let a = Double(i) / 96 * 2 * .pi
                let dot = CGRect(x: c.x + cos(a) * r - 1.2, y: c.y + sin(a) * r - 1.2, width: 2.4, height: 2.4)
                ctx.fill(Path(ellipseIn: dot), with: .color(theme.accent.opacity(i % 4 == 0 ? 0.9 : 0.35)))
            }
        }
    }
}

private struct Record: View {
    let theme: Theme
    let artwork: URL?
    let seed: String

    var body: some View {
        GeometryReader { geo in
            let d = geo.size.width
            ZStack {
                Grooves(theme: theme).equatable().drawingGroup()
                // Label
                ZStack {
                    LinearGradient(colors: [theme.labelA, theme.labelB], startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let artwork {
                        AsyncImage(url: artwork) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                        }
                    }
                }
                .frame(width: d * 0.36, height: d * 0.36)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 1))
                Circle().fill(theme.vinyl).frame(width: d * 0.035)
                Circle().strokeBorder(.white.opacity(0.5), lineWidth: 0.8).frame(width: d * 0.035)
            }
            .frame(width: d, height: d)
        }
    }
}

private struct Grooves: View, Equatable {
    let theme: Theme
    var body: some View {
        ZStack {
            Circle().fill(theme.vinyl)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                var rng = SplitMix64(seed: 7)
                var r = size.width * 0.20
                while r < size.width * 0.485 {
                    let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                    ctx.stroke(ring, with: .color(.white.opacity(0.025 + rng.unit() * 0.05)), lineWidth: 0.6)
                    r += 1.6 + rng.unit() * 1.4
                }
            }
            // Light sheen that makes the rotation visible
            Circle().fill(AngularGradient(
                stops: [.init(color: .clear, location: 0), .init(color: .white.opacity(0.20), location: 0.06),
                        .init(color: .clear, location: 0.16), .init(color: .clear, location: 0.5),
                        .init(color: .white.opacity(0.14), location: 0.56), .init(color: .clear, location: 0.66),
                        .init(color: .clear, location: 1)],
                center: .center))
        }
    }
}

private struct Tonearm: View {
    let theme: Theme
    let lifted: Bool

    var body: some View {
        Canvas { ctx, size in
            let s = size.width
            let pivot = CGPoint(x: s * 0.94, y: s * 0.06)
            let length = s * 0.88
            let tip = CGPoint(x: pivot.x, y: pivot.y + length)
            // Base
            ctx.fill(Path(ellipseIn: CGRect(x: pivot.x - s * 0.075, y: pivot.y - s * 0.075, width: s * 0.15, height: s * 0.15)),
                     with: .linearGradient(Gradient(colors: [theme.chassis.lighter(0.3), theme.chassisDark]),
                                           startPoint: CGPoint(x: pivot.x - s * 0.07, y: pivot.y - s * 0.07),
                                           endPoint: CGPoint(x: pivot.x + s * 0.07, y: pivot.y + s * 0.07)))
            // Counterweight
            ctx.fill(Path(roundedRect: CGRect(x: pivot.x - s * 0.03, y: pivot.y - s * 0.12, width: s * 0.06, height: s * 0.07), cornerRadius: 3),
                     with: .color(theme.chassisDark.darker(0.25)))
            // Arm
            var arm = Path(); arm.move(to: pivot); arm.addLine(to: tip)
            ctx.stroke(arm, with: .color(theme.chassis.lighter(0.25)), style: StrokeStyle(lineWidth: s * 0.02, lineCap: .round))
            // Headshell
            ctx.fill(Path(roundedRect: CGRect(x: tip.x - s * 0.028, y: tip.y - s * 0.025, width: s * 0.056, height: s * 0.07), cornerRadius: 3),
                     with: .color(theme.accent))
            ctx.fill(Path(ellipseIn: CGRect(x: pivot.x - s * 0.02, y: pivot.y - s * 0.02, width: s * 0.04, height: s * 0.04)),
                     with: .color(.black.opacity(0.6)))
        }
        .shadow(color: .black.opacity(lifted ? 0.4 : 0.55), radius: lifted ? 9 : 3, x: lifted ? -4 : -1, y: lifted ? 8 : 3)
        .allowsHitTesting(false)
    }
}
