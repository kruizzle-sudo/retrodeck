import SwiftUI

struct Artwork: View {
    let url: URL?
    var size: CGFloat = 48
    var seed: String = ""
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            LinearGradient(colors: [theme.labelA, theme.labelB], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "opticaldisc").foregroundStyle(.black.opacity(0.35)).font(.system(size: size * 0.45))
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.black.opacity(0.4), lineWidth: 1))
    }
}

struct TrackRow: View {
    let track: Track
    var isCurrent = false
    @Environment(\.theme) private var theme
    @EnvironmentObject private var player: PlayerStore

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: track.artwork, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).font(.body.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(isCurrent ? theme.accent : theme.ink)
                Text(track.artist).font(.subheadline).lineLimit(1).foregroundStyle(theme.inkDim)
            }
            Spacer(minLength: 8)
            if isCurrent { Image(systemName: "waveform").foregroundStyle(theme.accent).symbolEffect(.variableColor.iterative) }
            Text(formatTime(track.durationMs)).font(.caption.monospacedDigit()).foregroundStyle(theme.inkDim)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button { player.enqueue(track) } label: { Label("Add to queue", systemImage: "text.badge.plus") }
        }
    }
}

struct CrateRow: View {
    let crate: Crate
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            if crate.kind == .likedSongs {
                ZStack {
                    LinearGradient(colors: [theme.accent, theme.accent.darker(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "heart.fill").foregroundStyle(.white)
                }
                .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Artwork(url: crate.artwork, size: 52)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(crate.name).font(.body.weight(.semibold)).lineLimit(1).foregroundStyle(theme.ink)
                Text(crate.subtitle).font(.subheadline).lineLimit(1).foregroundStyle(theme.inkDim)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Small deck strip shown above the tab bar on browse screens.
struct MiniDeck: View {
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        if let state = player.state, let track = state.track {
            HStack(spacing: 10) {
                Artwork(url: track.artwork, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(track.artist).font(.caption).lineLimit(1).foregroundStyle(theme.display.opacity(0.7))
                }
                Spacer(minLength: 4)
                SpectrumBar(columns: 10, segments: 8).frame(width: 64, height: 28)
                Button { player.togglePlay() } label: {
                    Image(systemName: state.isPlaying ? "pause.fill" : "play.fill").frame(width: 40, height: 36)
                }
                .buttonStyle(KeyStyle(prominent: true))
                .accessibilityLabel(state.isPlaying ? "Pause" : "Play")
            }
            .foregroundStyle(theme.display)
            .padding(10)
            .recessed(theme, radius: 14)
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }
}

// MARK: - Library

struct LibraryView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.theme) private var theme
    @State private var crates: [Crate] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(theme.accent).listRowBackground(Color.clear) }
                ForEach(crates) { crate in
                    NavigationLink(value: crate) { CrateRow(crate: crate) }
                        .listRowBackground(theme.panel.opacity(0.28))
                }
            }
            .scrollContentBackground(.hidden)
            .overlay { if loading && crates.isEmpty { ProgressView() } }
            .navigationTitle("Crate")
            .navigationDestination(for: Crate.self) { CrateDetailView(crate: $0) }
            .refreshable { await load() }
            .task { await load() }
            .safeAreaInset(edge: .bottom) { MiniDeck() }
            .background(SurfaceView())
        }
    }

    private func load() async {
        guard let service = app.service else { return }
        do {
            crates = try await service.crates()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

struct CrateDetailView: View {
    let crate: Crate
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme
    @State private var tracks: [Track] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    CrateRow(crate: crate)
                    Spacer()
                    Button { player.play(crate: crate) } label: {
                        Label("Spin", systemImage: "play.fill").padding(.horizontal, 12).frame(minHeight: 40)
                    }
                    .buttonStyle(KeyStyle(prominent: true))
                }
                .listRowBackground(Color.clear)
            }
            if let error { Text(error).foregroundStyle(theme.accent).listRowBackground(Color.clear) }
            ForEach(tracks) { track in
                Button { player.play(track, in: crate, siblings: tracks) } label: {
                    TrackRow(track: track, isCurrent: player.state?.track?.uri == track.uri)
                }
                .buttonStyle(.plain)
                .listRowBackground(theme.panel.opacity(0.28))
            }
        }
        .scrollContentBackground(.hidden)
        .overlay { if loading && tracks.isEmpty { ProgressView() } }
        .navigationTitle(crate.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { tracks = try await app.service?.tracks(in: crate) ?? [] } catch { self.error = error.localizedDescription }
            loading = false
        }
        .safeAreaInset(edge: .bottom) { MiniDeck() }
        .background(SurfaceView())
    }
}

// MARK: - Search

struct SearchView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme
    @State private var query = ""
    @State private var results = SearchResults()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(theme.accent).listRowBackground(Color.clear) }
                if !results.tracks.isEmpty {
                    Section("Tracks") {
                        ForEach(results.tracks) { track in
                            Button { player.play(track, in: nil, siblings: results.tracks) } label: {
                                TrackRow(track: track, isCurrent: player.state?.track?.uri == track.uri)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(theme.panel.opacity(0.28))
                        }
                    }
                }
                crateSection("Albums", results.albums)
                crateSection("Playlists", results.playlists)
            }
            .scrollContentBackground(.hidden)
            .overlay {
                if results.isEmpty && !query.isEmpty && error == nil {
                    ContentUnavailableView.search(text: query)
                } else if query.isEmpty {
                    ContentUnavailableView("Dig for a record", systemImage: "magnifyingglass",
                                           description: Text("Search tracks, albums and playlists."))
                }
            }
            .navigationTitle("Search")
            .navigationDestination(for: Crate.self) { CrateDetailView(crate: $0) }
            .searchable(text: $query, prompt: "Songs, albums, playlists")
            .task(id: query) { await search() }
            .safeAreaInset(edge: .bottom) { MiniDeck() }
            .background(SurfaceView())
        }
    }

    @ViewBuilder
    private func crateSection(_ title: String, _ crates: [Crate]) -> some View {
        if !crates.isEmpty {
            Section(title) {
                ForEach(crates) { crate in
                    NavigationLink(value: crate) { CrateRow(crate: crate) }
                        .listRowBackground(theme.panel.opacity(0.28))
                }
            }
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { results = SearchResults(); error = nil; return }
        try? await Task.sleep(for: .milliseconds(350))   // debounce; cancelled when `query` changes
        guard !Task.isCancelled, let service = app.service else { return }
        do {
            results = try await service.search(q)
            error = nil
        } catch is CancellationError {
        } catch {
            if (error as? URLError)?.code != .cancelled { self.error = error.localizedDescription }
        }
    }
}
