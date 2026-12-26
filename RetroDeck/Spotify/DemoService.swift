import Foundation

/// Offline stand-in for Spotify so the UI can be explored (and tested) without an account.
/// Playback is a clock; there is no audio.
@MainActor
final class DemoService: MusicService {
    private static func t(_ n: String, _ a: String, _ al: String, _ sec: Int) -> Track {
        Track(uri: "demo:\(n)", name: n, artist: a, album: al, artwork: nil, durationMs: sec * 1000)
    }

    static let catalog: [Track] = [
        t("Midnight Circuit", "Neon Static", "Analog Dreams", 214),
        t("Vinyl Sunrise", "The Wax Prophets", "Side A", 187),
        t("Crossfade to Gold", "DJ Palisade", "Back2Back", 243),
        t("Tape Hiss Lullaby", "Cassette Ghost", "Lo-Fi Lore", 162),
        t("Hot Wax Heartbeat", "The Wax Prophets", "Side B", 205),
        t("Chrome Horizons", "Neon Static", "Analog Dreams", 231),
        t("Nine Volt Love", "Battery Kids", "Low Charge", 176),
        t("Sub Bass Cathedral", "DJ Palisade", "Deep Cuts", 268),
        t("Polaroid Skyline", "Cassette Ghost", "Lo-Fi Lore", 198),
        t("Turntable Hearts", "Battery Kids", "Low Charge", 189),
    ]

    private let crateList: [Crate] = [
        .liked,
        Crate(kind: .playlist, id: "d1", uri: "demo:p1", name: "Friday Night Spin", subtitle: "Playlist · You · 6 tracks", artwork: nil),
        Crate(kind: .playlist, id: "d2", uri: "demo:p2", name: "Lo-Fi Basement", subtitle: "Playlist · You · 4 tracks", artwork: nil),
        Crate(kind: .album, id: "d3", uri: "demo:a1", name: "Analog Dreams", subtitle: "Album · Neon Static", artwork: nil),
    ]

    private var line: [Track] = DemoService.catalog
    private var index = 0
    private var playing = true
    private var baseMs = 38_000
    private var baseDate = Date()
    private var volume = 70
    private var shuffle = false
    private var repeatMode: RepeatMode = .off

    private func settle() {
        guard playing else { return }
        var elapsed = Int(Date().timeIntervalSince(baseDate) * 1000)
        while baseMs + elapsed >= line[index].durationMs {
            elapsed -= line[index].durationMs - baseMs
            index = (index + 1) % line.count
            baseMs = 0
        }
        baseMs += elapsed
        baseDate = Date()
    }

    func playback() async throws -> PlaybackState? {
        settle()
        return PlaybackState(track: line[index], isPlaying: playing, progressMs: baseMs, volumePercent: volume,
                             shuffle: shuffle, repeatMode: repeatMode, deviceName: "Demo Deck", fetchedAt: Date())
    }

    func queue() async throws -> [Track] {
        (1...5).map { line[(index + $0) % line.count] }
    }

    func play(track: Track, context: Crate?, siblings: [Track]) async throws {
        let start = siblings.firstIndex(of: track) ?? 0
        line = Array(siblings[start...]) + Array(siblings[..<start])
        index = 0; baseMs = 0; baseDate = Date(); playing = true
    }

    func play(crate: Crate) async throws {
        let list = try await tracks(in: crate)
        guard let first = list.first else { return }
        try await play(track: first, context: crate, siblings: list)
    }

    func resume() async throws { baseDate = Date(); playing = true }
    func pause() async throws { settle(); playing = false }
    func next() async throws { index = (index + 1) % line.count; baseMs = 0; baseDate = Date() }
    func previous() async throws {
        settle()
        if baseMs > 3000 { baseMs = 0 } else { index = (index - 1 + line.count) % line.count; baseMs = 0 }
        baseDate = Date()
    }
    func seek(toMs: Int) async throws { baseMs = toMs; baseDate = Date() }
    func setVolume(_ percent: Int) async throws { volume = percent }
    func setShuffle(_ on: Bool) async throws { shuffle = on }
    func setRepeat(_ mode: RepeatMode) async throws { repeatMode = mode }
    func addToQueue(_ track: Track) async throws { line.insert(track, at: min(index + 1, line.count)) }

    func crates() async throws -> [Crate] { crateList }

    func tracks(in crate: Crate) async throws -> [Track] {
        switch crate.id {
        case "d1": return Array(Self.catalog.prefix(6))
        case "d2": return Array(Self.catalog[3..<7])
        case "d3": return Self.catalog.filter { $0.album == "Analog Dreams" }
        default: return Self.catalog
        }
    }

    func search(_ query: String) async throws -> SearchResults {
        let q = query.lowercased()
        return SearchResults(
            tracks: Self.catalog.filter { $0.name.lowercased().contains(q) || $0.artist.lowercased().contains(q) },
            albums: crateList.filter { $0.kind == .album && $0.name.lowercased().contains(q) },
            playlists: crateList.filter { $0.kind == .playlist && $0.name.lowercased().contains(q) })
    }

    func profileName() async throws -> String? { "Demo DJ" }
}
