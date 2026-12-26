import Foundation

// MARK: - DTOs (tolerant: Spotify keeps trimming fields)

private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

private struct Paging<T: Decodable>: Decodable {
    let items: [Lossy<T>]
    let next: String?
}

private struct ImageDTO: Decodable { let url: String; let width: Int? }
private struct ArtistDTO: Decodable { let name: String }
private struct OwnerDTO: Decodable { let display_name: String? }
private struct CountDTO: Decodable { let total: Int? }
private struct ShowDTO: Decodable { let name: String?; let images: [ImageDTO]? }

private struct AlbumDTO: Decodable {
    let id: String
    let uri: String
    let name: String
    let artists: [ArtistDTO]?
    let images: [ImageDTO]?
}

private struct TrackDTO: Decodable {
    let uri: String
    let name: String
    let duration_ms: Int?
    let artists: [ArtistDTO]?
    let album: AlbumDTO?
    let show: ShowDTO?
}

/// Playlist entries and saved tracks both wrap a track as `item` (new) or `track` (old).
private struct EntryDTO: Decodable {
    let item: Lossy<TrackDTO>?
    let track: Lossy<TrackDTO>?
    var resolved: TrackDTO? { item?.value ?? track?.value }
}

private struct SavedAlbumDTO: Decodable { let album: AlbumDTO }

private struct PlaylistDTO: Decodable {
    let id: String
    let uri: String
    let name: String
    let owner: OwnerDTO?
    let images: [ImageDTO]?
    let items: CountDTO?
    let tracks: CountDTO?
}

private struct DeviceDTO: Decodable {
    let id: String?
    let name: String?
    let is_active: Bool?
    let volume_percent: Int?
}

private struct PlayerDTO: Decodable {
    let is_playing: Bool?
    let progress_ms: Int?
    let shuffle_state: Bool?
    let repeat_state: String?
    let device: DeviceDTO?
    let item: Lossy<TrackDTO>?
}

private struct QueueDTO: Decodable { let queue: [Lossy<TrackDTO>] }
private struct DevicesDTO: Decodable { let devices: [DeviceDTO] }
private struct SearchDTO: Decodable {
    let tracks: Paging<TrackDTO>?
    let albums: Paging<AlbumDTO>?
    let playlists: Paging<PlaylistDTO>?
}
private struct ProfileDTO: Decodable { let display_name: String? }
private struct APIErrorBody: Decodable {
    struct Inner: Decodable { let message: String?; let reason: String? }
    let error: Inner?
}

private func bestImage(_ images: [ImageDTO]?) -> URL? {
    guard let images, !images.isEmpty else { return nil }
    let sorted = images.sorted { ($0.width ?? 0) < ($1.width ?? 0) }
    let pick = sorted.first { ($0.width ?? 0) >= 300 } ?? sorted.last!
    return URL(string: pick.url)
}

private extension TrackDTO {
    func domain(albumName: String? = nil, artwork: URL? = nil) -> Track {
        Track(uri: uri,
              name: name,
              artist: artists?.map(\.name).joined(separator: ", ") ?? show?.name ?? "",
              album: album?.name ?? albumName ?? show?.name ?? "",
              artwork: bestImage(album?.images ?? show?.images) ?? artwork,
              durationMs: duration_ms ?? 0)
    }
}

// MARK: - Service

@MainActor
final class SpotifyWebService: MusicService {
    private let auth: SpotifyAuth
    private let urlSession = URLSession(configuration: .default)
    private let decoder = JSONDecoder()
    private let apiBase = "https://api.spotify.com/v1"

    init(auth: SpotifyAuth) { self.auth = auth }

    // MARK: Transport

    @discardableResult
    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [],
                         json: [String: Any]? = nil) async throws -> Data {
        var comps = URLComponents(string: apiBase + path)!
        if !query.isEmpty { comps.queryItems = query }
        return try await request(method, url: comps.url!, json: json)
    }

    @discardableResult
    private func request(_ method: String, url: URL, json: [String: Any]? = nil) async throws -> Data {
        var refreshed = false
        while true {
            let token = try await auth.validToken()
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let json {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: json)
            } else if method != "GET" {
                req.setValue("0", forHTTPHeaderField: "Content-Length")
            }
            let (data, response) = try await urlSession.data(for: req)
            guard let http = response as? HTTPURLResponse else { throw ServiceError.http(0, nil) }
            switch http.statusCode {
            case 200..<300: return data
            case 401 where !refreshed:
                refreshed = true
                auth.expireAccessToken()
            case 401: throw ServiceError.unauthorized
            case 429:
                throw ServiceError.rateLimited(retryAfter: Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 3)
            default: throw Self.map(status: http.statusCode, body: data)
            }
        }
    }

    private static func map(status: Int, body: Data) -> ServiceError {
        let e = (try? JSONDecoder().decode(APIErrorBody.self, from: body))?.error
        if e?.reason == "NO_ACTIVE_DEVICE" { return .noActiveDevice }
        if e?.reason == "PREMIUM_REQUIRED" { return .premiumRequired }
        return .http(status, e?.message)
    }

    private func collect<T: Decodable>(_ path: String, query: [URLQueryItem], as: T.Type,
                                       maxPages: Int = 6) async throws -> [T] {
        var out: [T] = []
        var data = try await request("GET", path, query: query)
        for _ in 0..<maxPages {
            let page = try decoder.decode(Paging<T>.self, from: data)
            out += page.items.compactMap(\.value)
            guard let next = page.next, let url = URL(string: next) else { break }
            data = try await request("GET", url: url)
        }
        return out
    }

    /// Runs a player command; if Spotify has no active device, wakes one and retries once.
    private func command(_ method: String, _ path: String, query: [URLQueryItem] = [],
                         json: [String: Any]? = nil) async throws {
        do {
            try await request(method, path, query: query, json: json)
        } catch ServiceError.noActiveDevice {
            guard try await wakeDevice() else { throw ServiceError.noActiveDevice }
            try await request(method, path, query: query, json: json)
        }
    }

    private func wakeDevice() async throws -> Bool {
        let data = try await request("GET", "/me/player/devices")
        let devices = try decoder.decode(DevicesDTO.self, from: data).devices
        guard let id = (devices.first { $0.is_active == true } ?? devices.first)?.id else { return false }
        try await request("PUT", "/me/player", json: ["device_ids": [id], "play": false])
        try? await Task.sleep(for: .milliseconds(700))
        return true
    }

    // MARK: Player

    func playback() async throws -> PlaybackState? {
        let sent = Date()
        let data = try await request("GET", "/me/player", query: [.init(name: "additional_types", value: "track,episode")])
        // Spotify sampled progress roughly mid-flight; stamping it at arrival would run the clock ~RTT/2 late.
        let sampledAt = sent.addingTimeInterval(Date().timeIntervalSince(sent) / 2)
        guard !data.isEmpty else { return nil }
        let dto = try decoder.decode(PlayerDTO.self, from: data)
        return PlaybackState(track: dto.item?.value?.domain(),
                             isPlaying: dto.is_playing ?? false,
                             progressMs: dto.progress_ms ?? 0,
                             volumePercent: dto.device?.volume_percent,
                             shuffle: dto.shuffle_state ?? false,
                             repeatMode: RepeatMode(rawValue: dto.repeat_state ?? "off") ?? .off,
                             deviceName: dto.device?.name,
                             fetchedAt: sampledAt)
    }

    func queue() async throws -> [Track] {
        let data = try await request("GET", "/me/player/queue")
        guard !data.isEmpty else { return [] }
        return try decoder.decode(QueueDTO.self, from: data).queue.compactMap { $0.value?.domain() }
    }

    func play(track: Track, context: Crate?, siblings: [Track]) async throws {
        let body: [String: Any]
        if let context, context.kind != .likedSongs {
            body = ["context_uri": context.uri, "offset": ["uri": track.uri]]
        } else {
            let start = siblings.firstIndex(of: track) ?? 0
            let uris = siblings[start...].prefix(100).map(\.uri)
            body = ["uris": uris.isEmpty ? [track.uri] : Array(uris)]
        }
        try await command("PUT", "/me/player/play", json: body)
    }

    func play(crate: Crate) async throws {
        if crate.kind == .likedSongs {
            let tracks = try await tracks(in: crate)
            try await command("PUT", "/me/player/play", json: ["uris": tracks.prefix(100).map(\.uri)])
        } else {
            try await command("PUT", "/me/player/play", json: ["context_uri": crate.uri])
        }
    }

    func resume() async throws { try await command("PUT", "/me/player/play") }
    func pause() async throws { try await command("PUT", "/me/player/pause") }
    func next() async throws { try await command("POST", "/me/player/next") }
    func previous() async throws { try await command("POST", "/me/player/previous") }

    func seek(toMs: Int) async throws {
        try await command("PUT", "/me/player/seek", query: [.init(name: "position_ms", value: String(toMs))])
    }

    func setVolume(_ percent: Int) async throws {
        try await command("PUT", "/me/player/volume", query: [.init(name: "volume_percent", value: String(percent))])
    }

    func setShuffle(_ on: Bool) async throws {
        try await command("PUT", "/me/player/shuffle", query: [.init(name: "state", value: on ? "true" : "false")])
    }

    func setRepeat(_ mode: RepeatMode) async throws {
        try await command("PUT", "/me/player/repeat", query: [.init(name: "state", value: mode.rawValue)])
    }

    func addToQueue(_ track: Track) async throws {
        try await command("POST", "/me/player/queue", query: [.init(name: "uri", value: track.uri)])
    }

    // MARK: Library

    func crates() async throws -> [Crate] {
        async let playlists = collect("/me/playlists", query: [.init(name: "limit", value: "50")],
                                      as: PlaylistDTO.self, maxPages: 4)
        async let albums = collect("/me/albums", query: [.init(name: "limit", value: "50")],
                                   as: SavedAlbumDTO.self, maxPages: 2)
        var out: [Crate] = [.liked]
        out += try await playlists.map { p in
            let count = (p.items ?? p.tracks)?.total
            let sub = ["Playlist", p.owner?.display_name, count.map { "\($0) tracks" }]
                .compactMap { $0 }.joined(separator: " · ")
            return Crate(kind: .playlist, id: p.id, uri: p.uri, name: p.name, subtitle: sub,
                         artwork: bestImage(p.images))
        }
        out += try await albums.map { a in
            Crate(kind: .album, id: a.album.id, uri: a.album.uri, name: a.album.name,
                  subtitle: "Album · " + (a.album.artists?.map(\.name).joined(separator: ", ") ?? ""),
                  artwork: bestImage(a.album.images))
        }
        return out
    }

    func tracks(in crate: Crate) async throws -> [Track] {
        switch crate.kind {
        case .likedSongs:
            return try await collect("/me/tracks", query: [.init(name: "limit", value: "50")],
                                     as: EntryDTO.self, maxPages: 4)
                .compactMap { $0.resolved?.domain() }
        case .playlist:
            return try await collect("/playlists/\(crate.id)/items",
                                     query: [.init(name: "limit", value: "50"),
                                             .init(name: "additional_types", value: "track")],
                                     as: EntryDTO.self, maxPages: 6)
                .compactMap { $0.resolved }
                .filter { !$0.uri.hasPrefix("spotify:local") }
                .map { $0.domain() }
        case .album:
            return try await collect("/albums/\(crate.id)/tracks", query: [.init(name: "limit", value: "50")],
                                     as: TrackDTO.self, maxPages: 4)
                .map { $0.domain(albumName: crate.name, artwork: crate.artwork) }
        }
    }

    func search(_ query: String) async throws -> SearchResults {
        let data = try await request("GET", "/search", query: [
            .init(name: "q", value: query),
            .init(name: "type", value: "track,album,playlist"),
            .init(name: "limit", value: "10"),   // hard cap since Feb 2026
        ])
        let dto = try decoder.decode(SearchDTO.self, from: data)
        return SearchResults(
            tracks: dto.tracks?.items.compactMap { $0.value?.domain() } ?? [],
            albums: dto.albums?.items.compactMap(\.value).map {
                Crate(kind: .album, id: $0.id, uri: $0.uri, name: $0.name,
                      subtitle: "Album · " + ($0.artists?.map(\.name).joined(separator: ", ") ?? ""),
                      artwork: bestImage($0.images))
            } ?? [],
            playlists: dto.playlists?.items.compactMap(\.value).map {
                Crate(kind: .playlist, id: $0.id, uri: $0.uri, name: $0.name,
                      subtitle: "Playlist · " + ($0.owner?.display_name ?? ""),
                      artwork: bestImage($0.images))
            } ?? [])
    }

    func profileName() async throws -> String? {
        let data = try await request("GET", "/me")
        return try decoder.decode(ProfileDTO.self, from: data).display_name
    }
}
