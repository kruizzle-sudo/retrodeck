import SwiftUI

/// The main screen, laid out for every iPhone Duo pose. Decisions use the window's own size and the
/// fold, never the device:
///
///  - `stacked`  portrait window (closed Duo, open Duo held upright): one deck, top to bottom
///  - `side`     short landscape window (closed Duo on its side): platter left, controls right
///  - `console`  wide landscape window (open Duo): Deck A | fold | Deck B, nothing under the crease
///  - `laptop`   open Duo folded like a laptop: deck above the crease, controls below it
struct DeckScreen: View {
    enum Layout: Equatable { case stacked, side, console, laptop }

    @Environment(\.foldOverride) private var foldOverride
    @Environment(\.theme) private var theme
    @State private var committed: Layout?

    var body: some View {
        GeometryReader { geo in
            if theme.layout == .clickWheel {
                PodDeck()
            } else {
                let fold = geo.fold(override: foldOverride)
                let proposed = Self.layout(for: geo.size, fold: fold)
                Group {
                    switch committed ?? proposed {
                    case .stacked: StackedDeck()
                    case .side: SideDeck(size: geo.size)
                    case .console: ConsoleDecks(size: geo.size, fold: fold.frame)
                    case .laptop: LaptopDecks(size: geo.size, fold: fold.frame)
                    }
                }
                // Unfolding passes through transient window sizes for ~130 ms; don't flash intermediate layouts.
                .task(id: proposed) {
                    if committed == nil { committed = proposed; return }
                    guard committed != proposed else { return }
                    try? await Task.sleep(for: .milliseconds(150))
                    if !Task.isCancelled { committed = proposed }
                }
            }
        }
        .background(SurfaceView())
    }

    static func layout(for size: CGSize, fold: FoldInfo) -> Layout {
        if fold.isActive { return fold.isVertical ? .console : .laptop }
        if size.height > size.width { return .stacked }
        return size.width >= 700 ? .console : .side
    }
}

// MARK: - Stacked (portrait)

private struct StackedDeck: View {
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        let state = player.state
        VStack(spacing: 10) {
            DeckHeader(part: .full)
            PlatterView(track: state?.track, spinning: state?.isPlaying ?? false, armDown: state?.isPlaying ?? false,
                        progress: { state?.fraction(at: $0) ?? 0 })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(-1)
            VFDDisplay(track: state?.track, deckLabel: "DECK A", state: state)
            SpectrumBar().frame(height: 56).padding(8).recessed(theme)
            PadStrip()
            SeekFader()
            TransportBar()
            VolumeRow()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

// MARK: - Side (landscape, short)

private struct SideDeck: View {
    let size: CGSize
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        let state = player.state
        HStack(spacing: 14) {
            PlatterView(track: state?.track, spinning: state?.isPlaying ?? false, armDown: state?.isPlaying ?? false,
                        progress: { state?.fraction(at: $0) ?? 0 })
                .frame(width: size.width * 0.42)
                .frame(maxHeight: .infinity)
            VStack(spacing: 8) {
                DeckHeader(part: .full)
                VFDDisplay(track: state?.track, deckLabel: "DECK A", state: state)
                SpectrumBar().frame(height: 36).padding(8).recessed(theme)
                PadStrip()
                SeekFader()
                TransportBar()
                VolumeRow()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

// MARK: - Console (open, landscape / book)

/// Deck A sits left of the fold, Deck B right of it. The sound bar is one analyser split across the fold
/// (low bands left, high bands right); the left half carries transport, the right half the meters and volume.
private struct ConsoleDecks: View {
    let size: CGSize
    let fold: CGRect
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        let state = player.state
        let next = player.upNext.first
        let half = SpectrumEngine.bandCount / 2
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                DeckHeader(part: .leading)
                PlatterView(track: state?.track, spinning: state?.isPlaying ?? false, armDown: state?.isPlaying ?? false,
                            progress: { state?.fraction(at: $0) ?? 0 })
                    .frame(maxHeight: .infinity)
                VFDDisplay(track: state?.track, deckLabel: "DECK A", state: state)
                SpectrumBar(slice: 0..<half).frame(height: 52).padding(8).recessed(theme)
                SeekFader()
                TransportBar()
            }
            .padding(.leading, 14).padding(.trailing, 10)
            .frame(width: max(fold.minX, 0))

            Color.clear.frame(width: fold.width)

            VStack(spacing: 8) {
                DeckHeader(part: .trailing)
                PlatterView(track: next, spinning: false, armDown: false, reactive: false)
                    .frame(maxHeight: .infinity)
                CuedDisplay(track: next)
                SpectrumBar(slice: half..<SpectrumEngine.bandCount).frame(height: 52).padding(8).recessed(theme)
                HStack(spacing: 8) {
                    VUMeter(label: "BASS", channel: .bass)
                    VUMeter(label: "TREBLE", channel: .treble)
                    VolumeFader(axis: .vertical).frame(width: 38)
                }
                .frame(height: 78)
                PadStrip()
            }
            .padding(.leading, 10).padding(.trailing, 14)
            .frame(width: max(size.width - fold.maxX, 0))
        }
        .padding(.vertical, 10)
    }
}

// MARK: - Laptop (open, horizontal fold)

private struct LaptopDecks: View {
    let size: CGSize
    let fold: CGRect
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        let state = player.state
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                DeckHeader(part: .full)
                PlatterView(track: state?.track, spinning: state?.isPlaying ?? false, armDown: state?.isPlaying ?? false,
                            progress: { state?.fraction(at: $0) ?? 0 })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VFDDisplay(track: state?.track, deckLabel: "DECK A", state: state)
            }
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 8)
            .frame(height: max(fold.minY, 0))

            Color.clear.frame(height: fold.height)

            VStack(spacing: 8) {
                SpectrumBar().frame(maxHeight: .infinity).padding(8).recessed(theme)
                PadStrip()
                SeekFader()
                TransportBar()
                VolumeRow()
            }
            .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 10)
            .frame(height: max(size.height - fold.maxY, 0))
        }
    }
}

// MARK: - Pieces

private struct VolumeRow: View {
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").foregroundStyle(theme.inkDim).imageScale(.small)
            VolumeFader().frame(height: 30)
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(theme.inkDim).imageScale(.small)
        }
    }
}

private struct CuedDisplay: View {
    let track: Track?
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("DECK B").font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(theme.display.opacity(0.55), in: RoundedRectangle(cornerRadius: 3))
                    .foregroundStyle(theme.panel)
                Text("CUED").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(theme.display.opacity(0.6))
                Spacer()
                Button { player.next() } label: {
                    Text("LOAD ▸").font(.system(size: 11, weight: .heavy, design: .monospaced)).padding(.horizontal, 8).padding(.vertical, 4)
                }
                .buttonStyle(KeyStyle())
                .disabled(track == nil)
            }
            Marquee(text: track?.name ?? "QUEUE EMPTY", height: 26)
                .font(.system(size: 21, weight: .bold, design: .monospaced))
            Text(track.map { [$0.artist, $0.album].filter { !$0.isEmpty }.joined(separator: " — ") } ?? "Add tracks from the Crate")
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(theme.display.opacity(0.75)).lineLimit(1)
            Text(track.map { formatTime($0.durationMs) } ?? "--:--")
                .font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(theme.display.opacity(0.9))
        }
        .foregroundStyle(theme.display.opacity(0.85))
        .shadow(color: theme.display.opacity(0.4), radius: 4)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recessed(theme)
    }
}

struct DeckHeader: View {
    enum Part { case full, leading, trailing }
    let part: Part
    @EnvironmentObject private var spectrum: SpectrumEngine
    @Environment(\.theme) private var theme

    var body: some View {
        HStack {
            if part != .trailing {
                Text("RETRODECK").font(.system(size: 15, weight: .black)).tracking(3).foregroundStyle(theme.ink)
            }
            if part != .leading || true { Spacer(minLength: 0) }
            if part != .leading {
                let live = spectrum.source == .microphone
                HStack(spacing: 6) {
                    Circle().fill(live ? theme.meter[0] : theme.meter[1]).frame(width: 7, height: 7)
                        .shadow(color: live ? theme.meter[0] : theme.meter[1], radius: 3)
                    Text(live ? "LIVE MIC" : "SIM").font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.inkDim)
                }
                Text(theme.name.uppercased()).font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.inkDim).padding(.leading, 8)
            }
        }
        .frame(height: 20)
    }
}
