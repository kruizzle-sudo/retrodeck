import Foundation

struct Track: Identifiable, Hashable {
    var id: String { uri }
    let uri: String
    let name: String
    let artist: String
    let album: String
    let artwork: URL?
    let durationMs: Int
}

/// A playable collection: playlist, album, or the user's Liked Songs.
struct Crate: Identifiable, Hashable {
    enum Kind: String { case likedSongs, playlist, album }
    let kind: Kind
    let id: String
    let uri: String
    let name: String
    let subtitle: String
    let artwork: URL?

    static let liked = Crate(kind: .likedSongs, id: "liked", uri: "spotify:collection:tracks",
                             name: "Liked Songs", subtitle: "Your saved tracks", artwork: nil)
}

enum RepeatMode: String {
    case off, context, track
    var next: RepeatMode {
        switch self {
        case .off: .context
        case .context: .track
        case .track: .off
        }
    }
}

struct PlaybackState {
    var track: Track?
    var isPlaying: Bool
    var progressMs: Int
    var volumePercent: Int?
    var shuffle: Bool
    var repeatMode: RepeatMode
    var deviceName: String?
    /// When `progressMs` was sampled; used to interpolate between polls.
    var fetchedAt: Date

    func position(at date: Date) -> Int {
        guard let track else { return progressMs }
        let elapsed = isPlaying ? Int(date.timeIntervalSince(fetchedAt) * 1000) : 0
        let pos = max(progressMs + elapsed, 0)
        return track.durationMs > 0 ? min(pos, track.durationMs) : pos
    }

    func fraction(at date: Date) -> Double {
        guard let track, track.durationMs > 0 else { return 0 }
        return Double(position(at: date)) / Double(track.durationMs)
    }
}

struct SearchResults {
    var tracks: [Track] = []
    var albums: [Crate] = []
    var playlists: [Crate] = []
    var isEmpty: Bool { tracks.isEmpty && albums.isEmpty && playlists.isEmpty }
}

enum ServiceError: LocalizedError {
    case noActiveDevice
    case premiumRequired
    case unauthorized
    case rateLimited(retryAfter: Int)
    case http(Int, String?)
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .noActiveDevice:
            "No active Spotify device. Open Spotify on this phone, start any song, then come back."
        case .premiumRequired:
            "Spotify Premium is required to control playback from other apps."
        case .unauthorized:
            "Spotify session expired. Please sign in again."
        case .rateLimited(let s):
            "Spotify is rate limiting requests. Retry in \(s)s."
        case .http(let code, let message):
            "Spotify error \(code)" + (message.map { ": \($0)" } ?? "")
        case .notConfigured:
            "No Spotify Client ID configured. Set SPOTIFY_CLIENT_ID in project.yml."
        }
    }
}

@MainActor
protocol MusicService: AnyObject {
    func playback() async throws -> PlaybackState?
    func queue() async throws -> [Track]
    func play(track: Track, context: Crate?, siblings: [Track]) async throws
    func play(crate: Crate) async throws
    func resume() async throws
    func pause() async throws
    func next() async throws
    func previous() async throws
    func seek(toMs: Int) async throws
    func setVolume(_ percent: Int) async throws
    func setShuffle(_ on: Bool) async throws
    func setRepeat(_ mode: RepeatMode) async throws
    func addToQueue(_ track: Track) async throws
    func crates() async throws -> [Crate]
    func tracks(in crate: Crate) async throws -> [Track]
    func search(_ query: String) async throws -> SearchResults
    func profileName() async throws -> String?
}
