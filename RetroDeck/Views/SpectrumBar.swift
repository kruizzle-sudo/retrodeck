import SwiftUI

/// The "sound effects" bar: a band analyser that moves with the music.
struct SpectrumBar: View {
    var columns: Int = SpectrumEngine.bandCount
    var segments: Int = 14
    /// Draw only part of the resampled bands (used to split one analyser across the Duo's fold).
    var slice: Range<Int>?

    @EnvironmentObject private var spectrum: SpectrumEngine
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.animation) { tl in
            let frame = spectrum.frame(at: tl.date, playback: player.state)
            let resampled = frame.resampled(columns)
            let bands = slice.map { Array(resampled.bands[$0]) } ?? resampled.bands
            let peaks = slice.map { Array(resampled.peaks[$0]) } ?? resampled.peaks
            Canvas { ctx, size in
                switch spectrum.barStyle {
                case .led: drawLED(ctx, size, bands, peaks)
                case .smooth: drawSolid(ctx, size, bands, peaks)
                case .mirror: drawMirror(ctx, size, bands)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func color(at f: Double) -> Color {
        f < 0.6 ? theme.meter[0] : (f < 0.85 ? theme.meter[1] : theme.meter[2])
    }

    private func drawLED(_ ctx: GraphicsContext, _ size: CGSize, _ bands: [Float], _ peaks: [Float]) {
        let n = bands.count, gap: CGFloat = 3, segGap: CGFloat = 2
        let w = (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
        let h = (size.height - segGap * CGFloat(segments - 1)) / CGFloat(segments)
        for i in 0..<n {
            let lit = Int((Double(bands[i]) * Double(segments)).rounded())
            let peak = min(segments - 1, Int((Double(peaks[i]) * Double(segments)).rounded()) - 1)
            let x = CGFloat(i) * (w + gap)
            for s in 0..<segments {
                let y = size.height - CGFloat(s + 1) * h - CGFloat(s) * segGap
                let c = color(at: Double(s) / Double(segments - 1))
                let on = s < lit || s == peak
                ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: 1.5),
                         with: .color(on ? c : c.opacity(0.10)))
            }
        }
    }

    private func drawSolid(_ ctx: GraphicsContext, _ size: CGSize, _ bands: [Float], _ peaks: [Float]) {
        let n = bands.count, gap: CGFloat = 3
        let w = (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
        let gradient = Gradient(colors: [theme.meter[0], theme.meter[1], theme.meter[2]])
        for i in 0..<n {
            let x = CGFloat(i) * (w + gap)
            let h = max(2, size.height * CGFloat(bands[i]))
            let rect = CGRect(x: x, y: size.height - h, width: w, height: h)
            ctx.fill(Path(roundedRect: rect, cornerRadius: 2),
                     with: .linearGradient(gradient, startPoint: CGPoint(x: 0, y: size.height), endPoint: .zero))
            let py = size.height - size.height * CGFloat(peaks[i]) - 3
            ctx.fill(Path(CGRect(x: x, y: max(py, 0), width: w, height: 2)), with: .color(theme.display))
        }
    }

    private func drawMirror(_ ctx: GraphicsContext, _ size: CGSize, _ bands: [Float]) {
        let n = bands.count, gap: CGFloat = 2
        let w = (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
        let mid = size.height / 2
        for i in 0..<n {
            let h = max(2, size.height * CGFloat(bands[i]))
            let c = color(at: Double(bands[i]))
            let rect = CGRect(x: CGFloat(i) * (w + gap), y: mid - h / 2, width: w, height: h)
            ctx.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .color(c))
        }
        var line = Path(); line.move(to: CGPoint(x: 0, y: mid)); line.addLine(to: CGPoint(x: size.width, y: mid))
        ctx.stroke(line, with: .color(theme.display.opacity(0.35)), lineWidth: 0.5)
    }
}

/// Analogue needle meter driven by a smoothed band-group level.
struct VUMeter: View {
    enum Channel { case bass, treble }
    let label: String
    let channel: Channel

    @EnvironmentObject private var spectrum: SpectrumEngine
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.animation) { tl in
            let f = spectrum.frame(at: tl.date, playback: player.state)
            let level = Double(channel == .bass ? f.bass : f.treble)
            Canvas { ctx, size in
                let face = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8)
                ctx.fill(face, with: .linearGradient(
                    Gradient(colors: [Color(hex: 0xF3E9C6), Color(hex: 0xD9C98F)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                let pivot = CGPoint(x: size.width / 2, y: size.height * 1.12)
                let radius = size.height * 0.98
                let a0 = -48.0, a1 = 48.0
                func point(_ deg: Double, _ r: CGFloat) -> CGPoint {
                    let rad = (deg - 90) * .pi / 180
                    return CGPoint(x: pivot.x + CGFloat(cos(rad)) * r, y: pivot.y + CGFloat(sin(rad)) * r)
                }
                var red = Path()
                red.addArc(center: pivot, radius: radius * 0.86, startAngle: .degrees(a0 + (a1 - a0) * 0.72 - 90),
                           endAngle: .degrees(a1 - 90), clockwise: false)
                ctx.stroke(red, with: .color(Color(hex: 0xC0392B)), lineWidth: 4)
                for t in 0...10 {
                    let deg = a0 + (a1 - a0) * Double(t) / 10
                    var tick = Path()
                    tick.move(to: point(deg, radius * (t % 5 == 0 ? 0.80 : 0.84)))
                    tick.addLine(to: point(deg, radius * 0.9))
                    ctx.stroke(tick, with: .color(Color(hex: 0x3B3320)), lineWidth: t % 5 == 0 ? 1.5 : 1)
                }
                var needle = Path()
                needle.move(to: pivot)
                needle.addLine(to: point(a0 + (a1 - a0) * min(max(level * 1.25, 0), 1), radius * 0.92))
                ctx.stroke(needle, with: .color(Color(hex: 0x1B1710)), lineWidth: 1.6)
                ctx.stroke(face, with: .color(.black.opacity(0.5)), lineWidth: 1)
            }
            .overlay(alignment: .bottomLeading) {
                Text(label).font(.system(size: 9, weight: .bold)).foregroundStyle(Color(hex: 0x3B3320)).padding(6)
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}
