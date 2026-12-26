import SwiftUI

/// Chunky hardware key with an LED.
struct KeyStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    var lit = false
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(prominent ? Color.white : theme.ink)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(
                        colors: prominent
                            ? [theme.accent.lighter(0.15), theme.accent.darker(0.15)]
                            : [theme.chassis.lighter(pressed ? 0 : 0.14), theme.chassisDark.lighter(pressed ? 0 : 0.04)],
                        startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(pressed ? 0.1 : 0.4), .black.opacity(0.45)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: .black.opacity(pressed ? 0.15 : 0.45), radius: pressed ? 1 : 4, y: pressed ? 1 : 3)
            )
            .overlay(alignment: .top) {
                Capsule()
                    .fill(lit ? theme.accent : theme.ink.opacity(0.18))
                    .frame(width: 16, height: 3)
                    .shadow(color: lit ? theme.accent : .clear, radius: 4)
                    .padding(.top, 5)
            }
            .offset(y: pressed ? 2 : 0)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.08), value: pressed)
    }
}

/// Horizontal or vertical channel fader. Reports continuous changes and a final commit.
struct FaderView: View {
    enum Axis { case horizontal, vertical }
    var axis: Axis = .horizontal
    var value: Double
    var onChange: (Double) -> Void = { _ in }
    var onCommit: (Double) -> Void

    @Environment(\.theme) private var theme
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { geo in
            let horizontal = axis == .horizontal
            let length = horizontal ? geo.size.width : geo.size.height
            let cap: CGFloat = 30
            let travel = max(length - cap, 1)
            let v = min(max(dragging ?? value, 0), 1)
            let offset = (horizontal ? v : 1 - v) * travel

            ZStack(alignment: .topLeading) {
                // Slot
                Capsule().fill(theme.panel)
                    .overlay(Capsule().strokeBorder(.black.opacity(0.6), lineWidth: 1))
                    .frame(width: horizontal ? nil : 6, height: horizontal ? 6 : nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Ticks
                Canvas { ctx, size in
                    for i in 0...10 {
                        let f = CGFloat(i) / 10
                        var p = Path()
                        if horizontal {
                            let x = cap / 2 + f * travel
                            p.move(to: CGPoint(x: x, y: size.height * 0.15)); p.addLine(to: CGPoint(x: x, y: size.height * 0.28))
                        } else {
                            let y = cap / 2 + f * travel
                            p.move(to: CGPoint(x: size.width * 0.15, y: y)); p.addLine(to: CGPoint(x: size.width * 0.28, y: y))
                        }
                        ctx.stroke(p, with: .color(theme.ink.opacity(0.45)), lineWidth: i % 5 == 0 ? 1.5 : 0.8)
                    }
                }
                // Cap
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [theme.chassis.lighter(0.35), theme.chassisDark.lighter(0.1)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(Rectangle().fill(theme.accent).frame(width: horizontal ? 2 : nil, height: horizontal ? nil : 2).padding(4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.5), lineWidth: 1))
                    .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
                    .frame(width: horizontal ? cap : min(geo.size.width, 34), height: horizontal ? min(geo.size.height, 34) : cap)
                    .offset(x: horizontal ? offset : (geo.size.width - min(geo.size.width, 34)) / 2,
                            y: horizontal ? (geo.size.height - min(geo.size.height, 34)) / 2 : offset)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let pos = horizontal ? g.location.x : g.location.y
                    let f = min(max((pos - cap / 2) / travel, 0), 1)
                    let result = horizontal ? f : 1 - f
                    dragging = result
                    onChange(result)
                }
                .onEnded { _ in
                    if let d = dragging { onCommit(d) }
                    dragging = nil
                })
        }
    }
}

struct Marquee: View {
    let text: String
    var height: CGFloat = 24
    @State private var textWidth: CGFloat = 0

    private struct WidthKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    var body: some View {
        GeometryReader { geo in
            let overflow = max(textWidth - geo.size.width, 0)
            TimelineView(.animation(paused: overflow == 0)) { tl in
                Text(text)
                    .lineLimit(1)
                    .fixedSize()
                    .background(GeometryReader { Color.clear.preference(key: WidthKey.self, value: $0.size.width) })
                    .offset(x: -Self.offset(at: tl.date, overflow: overflow))
                    .frame(width: geo.size.width, alignment: .leading)
            }
        }
        .frame(height: height)
        .clipped()
        .onPreferenceChange(WidthKey.self) { textWidth = $0 }
    }

    private static func offset(at date: Date, overflow: CGFloat) -> CGFloat {
        guard overflow > 0 else { return 0 }
        let speed = 35.0, pause = 1.5
        let travel = Double(overflow) / speed
        let cycle = 2 * (travel + pause)
        let t = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
        switch t {
        case ..<pause: return 0
        case ..<(pause + travel): return CGFloat((t - pause) * speed)
        case ..<(2 * pause + travel): return overflow
        default: return overflow - CGFloat((t - (2 * pause + travel)) * speed)
        }
    }
}

func formatTime(_ ms: Int) -> String {
    let s = max(ms, 0) / 1000
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// Glowing readout: title, artist, elapsed / remaining.
struct VFDDisplay: View {
    let track: Track?
    let deckLabel: String
    let state: PlaybackState?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(deckLabel).font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(theme.display, in: RoundedRectangle(cornerRadius: 3))
                    .foregroundStyle(theme.panel)
                Spacer()
                if let device = state?.deviceName {
                    Text(device.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.display.opacity(0.6)).lineLimit(1)
                }
            }
            Marquee(text: track?.name ?? "NO TRACK LOADED", height: 26)
                .font(.system(size: 21, weight: .bold, design: .monospaced))
            Text(subtitle).font(.system(size: 13, design: .monospaced))
                .foregroundStyle(theme.display.opacity(0.75)).lineLimit(1)
            if let track, let state {
                TimelineView(.periodic(from: .now, by: 0.25)) { tl in
                    let pos = state.position(at: tl.date)
                    HStack {
                        Text(formatTime(pos))
                        Spacer()
                        Text("-" + formatTime(track.durationMs - pos))
                    }
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.display.opacity(0.9))
                }
            }
        }
        .foregroundStyle(theme.display)
        .shadow(color: theme.display.opacity(0.65), radius: 5)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recessed(theme)
    }

    private var subtitle: String {
        guard let track else { return "Start something in Spotify or open the Crate" }
        return [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " — ")
    }
}

struct TransportBar: View {
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        let s = player.state
        HStack(spacing: 10) {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(KeyStyle(lit: s?.shuffle ?? false))
            .accessibilityLabel("Shuffle")

            Button { player.previous() } label: {
                Image(systemName: "backward.end.fill").frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(KeyStyle())
            .accessibilityLabel("Previous")

            Button { player.togglePlay() } label: {
                Image(systemName: s?.isPlaying == true ? "pause.fill" : "play.fill")
                    .font(.title2).frame(maxWidth: .infinity, minHeight: 60)
            }
            .buttonStyle(KeyStyle(lit: s?.isPlaying ?? false, prominent: true))
            .layoutPriority(1)
            .accessibilityLabel(s?.isPlaying == true ? "Pause" : "Play")

            Button { player.next() } label: {
                Image(systemName: "forward.end.fill").frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(KeyStyle())
            .accessibilityLabel("Next")

            Button { player.cycleRepeat() } label: {
                Image(systemName: s?.repeatMode == .track ? "repeat.1" : "repeat").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(KeyStyle(lit: (s?.repeatMode ?? .off) != .off))
            .accessibilityLabel("Repeat")
        }
        .font(.body.weight(.semibold))
    }
}

/// Seek fader driven by interpolated playback position.
struct SeekFader: View {
    @EnvironmentObject private var player: PlayerStore

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.2)) { tl in
            FaderView(axis: .horizontal, value: player.state?.fraction(at: tl.date) ?? 0) { player.seek(fraction: $0) }
        }
        .frame(height: 34)
        .disabled(player.state?.track == nil)
        .accessibilityLabel("Seek")
    }
}

struct VolumeFader: View {
    var axis: FaderView.Axis = .horizontal
    @EnvironmentObject private var player: PlayerStore

    var body: some View {
        FaderView(axis: axis, value: Double(player.state?.volumePercent ?? 50) / 100) { player.setVolume($0) }
            .disabled(player.state?.volumePercent == nil)
            .opacity(player.state?.volumePercent == nil ? 0.4 : 1)
            .accessibilityLabel("Volume")
    }
}
