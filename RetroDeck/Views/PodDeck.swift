import SwiftUI
import UIKit

// MARK: - Model

/// Menu navigation for the click-wheel themes: a stack of list screens plus Now Playing, driven by the
/// wheel (scroll), its five buttons, or touch. Lives in `PodDeck` so it survives fold/rotation changes.
@MainActor
final class PodModel: ObservableObject {
    enum Route: Equatable {
        case main, music, playlists, albums
        case crate(Crate)
        case search, nowPlaying, effects, settings, themes
    }

    enum Action {
        case push(Route)
        case play(Track, Crate?, [Track])
        case playCrate(Crate)
        case theme(String)
        case pad(SFXPad)
        case toggleShuffle, cycleRepeat
    }

    struct Item: Identifiable {
        let id: String
        var title: String
        var subtitle: String?
        var trailing: String?
        var chevron = false
        var action: Action
    }

    struct Frame: Identifiable {
        let id = UUID()
        var route: Route
        var title: String
        var items: [Item] = []
        var selected = 0
        var filter = ""
        var filterOpen = false
        var loading = false
        var error: String?

        var isFilterable: Bool {
            switch route {
            case .playlists, .albums, .crate: true
            default: false
            }
        }
    }

    enum Button { case menu, center, next, previous, playPause }

    @Published private(set) var stack: [Frame]
    /// True while the filter field has the keyboard; the deck hides the wheel to make room.
    @Published var typing = false
    @Published private(set) var scrubMode = false
    @Published private(set) var pendingVolume: Double?
    @Published private(set) var pendingSeek: Double?
    @Published private(set) var showVolume = false

    private weak var app: AppModel?
    private weak var player: PlayerStore?
    private weak var themes: ThemeStore?
    private weak var sfx: SFXEngine?

    private var cratesCache: [Crate]?
    private var searchTask: Task<Void, Never>?
    private var volumeTask: Task<Void, Never>?
    private var seekTask: Task<Void, Never>?
    private let tick = UISelectionFeedbackGenerator()
    private let click = UIImpactFeedbackGenerator(style: .light)

    init() {
        stack = [Frame(route: .main, title: "RetroDeck", items: PodModel.mainItems)]
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    func bind(app: AppModel, player: PlayerStore, themes: ThemeStore, sfx: SFXEngine) {
        self.app = app; self.player = player; self.themes = themes; self.sfx = sfx
    }

    // MARK: Screens

    private static let mainItems: [Item] = [
        Item(id: "music", title: "Music", chevron: true, action: .push(.music)),
        Item(id: "now", title: "Now Playing", chevron: true, action: .push(.nowPlaying)),
        Item(id: "search", title: "Search", chevron: true, action: .push(.search)),
        Item(id: "fx", title: "Effects", chevron: true, action: .push(.effects)),
        Item(id: "settings", title: "Settings", chevron: true, action: .push(.settings)),
    ]

    var current: Frame { stack[stack.count - 1] }

    /// Items for the current screen, after the filter. Settings and Themes are rebuilt on every read
    /// so their on/off and tick marks follow the live player and theme.
    var visible: [Item] {
        let f = current
        let all = items(of: f)
        guard f.route != .search else { return all }
        let q = f.filter.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.title.localizedStandardContains(q) || ($0.subtitle?.localizedStandardContains(q) ?? false)
        }
    }

    private func items(of f: Frame) -> [Item] {
        switch f.route {
        case .settings:
            let s = player?.state
            return [
                Item(id: "themes", title: "Themes", chevron: true, action: .push(.themes)),
                Item(id: "shuffle", title: "Shuffle", trailing: (s?.shuffle ?? false) ? "On" : "Off", action: .toggleShuffle),
                Item(id: "repeat", title: "Repeat", trailing: Self.label(s?.repeatMode ?? .off), action: .cycleRepeat),
            ]
        case .themes:
            return Theme.all.map {
                Item(id: $0.id, title: $0.name, subtitle: $0.tagline,
                     trailing: $0.id == themes?.currentID ? "✓" : nil, action: .theme($0.id))
            }
        default:
            return f.items
        }
    }

    private static func label(_ m: RepeatMode) -> String {
        switch m { case .off: "Off"; case .context: "All"; case .track: "One" }
    }

    private func title(for route: Route) -> String {
        switch route {
        case .main: "RetroDeck"
        case .music: "Music"
        case .playlists: "Playlists"
        case .albums: "Albums"
        case .crate(let c): c.name
        case .search: "Search"
        case .nowPlaying: "Now Playing"
        case .effects: "Effects"
        case .settings: "Settings"
        case .themes: "Themes"
        }
    }

    func push(_ route: Route) {
        var f = Frame(route: route, title: title(for: route))
        switch route {
        case .music:
            f.items = [
                Item(id: "playlists", title: "Playlists", chevron: true, action: .push(.playlists)),
                Item(id: "albums", title: "Albums", chevron: true, action: .push(.albums)),
                Item(id: "liked", title: "Liked Songs", chevron: true, action: .push(.crate(.liked))),
            ]
        case .playlists, .albums, .crate:
            f.loading = true
        case .search:
            f.filterOpen = true
        case .effects:
            f.items = SFXPad.allCases.map { Item(id: $0.rawValue, title: $0.title.capitalized, action: .pad($0)) }
        case .themes:
            f.selected = Theme.all.firstIndex { $0.id == themes?.currentID } ?? 0
        case .main, .nowPlaying, .settings:
            break
        }
        stack.append(f)
        if f.loading { load(f.id, route) }
    }

    private func load(_ id: UUID, _ route: Route) {
        Task { [weak self] in
            guard let self else { return }
            do {
                switch route {
                case .playlists, .albums:
                    let kind: Crate.Kind = route == .playlists ? .playlist : .album
                    let crates = try await self.crates().filter { $0.kind == kind }
                    self.update(id) { f in
                        f.items = crates.enumerated().map { i, c in
                            Item(id: "\(i)-\(c.id)", title: c.name, subtitle: c.subtitle, chevron: true, action: .push(.crate(c)))
                        }
                    }
                case .crate(let crate):
                    let tracks = try await self.app?.service?.tracks(in: crate) ?? []
                    self.update(id) { f in
                        f.items = [Item(id: "all", title: "Play All", action: .playCrate(crate))]
                            + tracks.enumerated().map { i, t in
                                Item(id: "\(i)-\(t.uri)", title: t.name, subtitle: t.artist, action: .play(t, crate, tracks))
                            }
                    }
                default: break
                }
                self.update(id) { $0.loading = false; $0.error = nil }
            } catch {
                if error is CancellationError { return }
                self.update(id) { $0.loading = false; $0.error = error.localizedDescription }
            }
        }
    }

    private func crates() async throws -> [Crate] {
        if let cratesCache { return cratesCache }
        let c = try await app?.service?.crates() ?? []
        cratesCache = c
        return c
    }

    private func update(_ id: UUID, _ change: (inout Frame) -> Void) {
        guard let i = stack.firstIndex(where: { $0.id == id }) else { return }
        change(&stack[i])
    }

    private func mutateCurrent(_ change: (inout Frame) -> Void) {
        change(&stack[stack.count - 1])
    }

    // MARK: Filter / search

    func toggleFilter() {
        mutateCurrent { f in
            guard f.isFilterable else { return }
            f.filterOpen.toggle()
            if !f.filterOpen { f.filter = ""; f.selected = 0 }
        }
    }

    func setFilter(_ text: String) {
        mutateCurrent { $0.filter = text; $0.selected = 0 }
        guard current.route == .search else { return }
        searchTask?.cancel()
        let q = text.trimmingCharacters(in: .whitespaces)
        let id = current.id
        guard !q.isEmpty else {
            update(id) { $0.items = []; $0.loading = false; $0.error = nil }
            return
        }
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))   // debounce; cancelled by the next keystroke
            guard !Task.isCancelled, let self, let service = self.app?.service else { return }
            self.update(id) { $0.loading = true }
            do {
                let r = try await service.search(q)
                guard !Task.isCancelled else { return }
                self.update(id) { f in f.items = Self.searchItems(r); f.loading = false; f.error = nil }
            } catch is CancellationError {
            } catch {
                guard (error as? URLError)?.code != .cancelled else { return }
                self.update(id) { $0.loading = false; $0.error = error.localizedDescription }
            }
        }
    }

    private static func searchItems(_ r: SearchResults) -> [Item] {
        var out: [Item] = []
        out += r.tracks.enumerated().map { i, t in
            Item(id: "t\(i)-\(t.uri)", title: t.name, subtitle: t.artist, action: .play(t, nil, r.tracks))
        }
        out += r.albums.enumerated().map { i, c in
            Item(id: "a\(i)-\(c.id)", title: c.name, subtitle: c.subtitle, chevron: true, action: .push(.crate(c)))
        }
        out += r.playlists.enumerated().map { i, c in
            Item(id: "p\(i)-\(c.id)", title: c.name, subtitle: c.subtitle, chevron: true, action: .push(.crate(c)))
        }
        return out
    }

    // MARK: Input

    /// Wheel rotation. `speed` (rad/s) accelerates long lists so a library of thousands is reachable.
    func wheelTick(_ steps: Int, speed: Double) {
        if current.route == .nowPlaying {
            scrubMode ? nudgeSeek(steps) : nudgeVolume(steps)
            tick.selectionChanged()
            return
        }
        let n = visible.count
        guard n > 0 else { return }
        let boost = n > 30 ? (speed > 10 ? 4 : speed > 6 ? 2 : 1) : 1
        let new = min(max(current.selected + steps * boost, 0), n - 1)
        guard new != current.selected else { return }
        mutateCurrent { $0.selected = new }
        tick.selectionChanged()
    }

    func press(_ b: Button) {
        click.impactOccurred()
        switch b {
        case .menu: back()
        case .center: activate()
        case .next: player?.next()
        case .previous: player?.previous()
        case .playPause: player?.togglePlay()
        }
    }

    func back() {
        if current.filterOpen && current.route != .search && !current.filter.isEmpty {
            mutateCurrent { $0.filter = ""; $0.selected = 0 }
        } else if stack.count > 1 {
            searchTask?.cancel()
            scrubMode = false
            stack.removeLast()
        }
    }

    func tap(_ index: Int) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        mutateCurrent { $0.selected = index }
        activate()
    }

    private func activate() {
        if current.route == .nowPlaying { scrubMode.toggle(); return }
        let v = visible
        guard v.indices.contains(current.selected) else { return }
        switch v[current.selected].action {
        case .push(let r): push(r)
        case .play(let t, let c, let sibs): player?.play(t, in: c, siblings: sibs); push(.nowPlaying)
        case .playCrate(let c): player?.play(crate: c); push(.nowPlaying)
        case .theme(let id): themes?.currentID = id
        case .pad(let p): sfx?.trigger(p)
        case .toggleShuffle: player?.toggleShuffle()
        case .cycleRepeat: player?.cycleRepeat()
        }
    }

    // MARK: Now Playing controls (debounced so a fast spin sends one request)

    private func nudgeVolume(_ steps: Int) {
        guard let player else { return }
        let base = pendingVolume ?? Double(player.state?.volumePercent ?? 50) / 100
        let v = min(max(base + Double(steps) * 0.04, 0), 1)
        pendingVolume = v
        showVolume = true
        volumeTask?.cancel()
        volumeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            player.setVolume(v)
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.pendingVolume = nil
            self?.showVolume = false
        }
    }

    private func nudgeSeek(_ steps: Int) {
        guard let player, let s = player.state, let t = s.track, t.durationMs > 0 else { return }
        let base = pendingSeek ?? s.fraction(at: Date())
        let f = min(max(base + Double(steps) * 5000 / Double(t.durationMs), 0), 1)
        pendingSeek = f
        seekTask?.cancel()
        seekTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            player.seek(fraction: f)
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self?.pendingSeek = nil
        }
    }
}

// MARK: - Deck

/// The click-wheel deck: LCD and wheel arranged for every Duo pose. Portrait stacks them; the open
/// book pose puts the LCD left of the crease and the wheel right of it; the laptop pose puts the LCD above.
struct PodDeck: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var player: PlayerStore
    @EnvironmentObject private var themes: ThemeStore
    @EnvironmentObject private var sfx: SFXEngine
    @Environment(\.foldOverride) private var foldOverride
    @StateObject private var pod = PodModel()

    private let margin: CGFloat = 12
    private let inset: CGFloat = 14     // inside the plate
    private let gap: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let fold = geo.fold(override: foldOverride)
            layout(size: geo.size, fold: fold)
        }
        .environmentObject(pod)
        .onAppear { pod.bind(app: app, player: player, themes: themes, sfx: sfx) }
    }

    @ViewBuilder
    private func layout(size: CGSize, fold: FoldInfo) -> some View {
        let typing = pod.typing
        switch DeckScreen.layout(for: size, fold: fold) {
        case .stacked:
            let cw = size.width - 2 * (margin + inset), ch = size.height - 2 * (margin + inset)
            let w = min(cw * 0.86, ch * 0.47, 320)
            let lcdH = typing ? ch : min(ch - w - gap, cw * 0.86)
            Plate {
                VStack(spacing: typing ? 0 : gap) {
                    PodLCD(size: CGSize(width: cw, height: max(lcdH, 0)))
                    PodWheel(diameter: w)
                        .frame(height: typing ? 0 : w)
                        .opacity(typing ? 0 : 1)
                        .allowsHitTesting(!typing)
                }
            }
            .padding(margin)

        case .side:
            let cw = size.width - 2 * (margin + inset), ch = size.height - 2 * (margin + inset)
            let w = min(ch, cw * 0.45)
            let lcdW = typing ? cw : cw - w - gap
            Plate {
                HStack(spacing: typing ? 0 : gap) {
                    PodLCD(size: CGSize(width: max(lcdW, 0), height: typing ? ch : min(ch, lcdW * 0.85)))
                    PodWheel(diameter: w)
                        .frame(width: typing ? 0 : w)
                        .opacity(typing ? 0 : 1)
                        .allowsHitTesting(!typing)
                }
            }
            .padding(margin)

        case .console:
            let left = max(fold.frame.minX, 0), right = max(size.width - fold.frame.maxX, 0)
            let ch = size.height - 2 * (margin + inset)
            HStack(spacing: 0) {
                let lw = left - 2 * (margin + inset)
                Plate { PodLCD(size: CGSize(width: max(lw, 0), height: min(ch, lw * 1.3))) }
                    .padding(margin).frame(width: left)
                Color.clear.frame(width: fold.frame.width)
                Plate { PodWheel(diameter: max(min(right - 2 * (margin + inset), ch), 0)) }
                    .padding(margin).frame(width: right)
            }

        case .laptop:
            let top = max(fold.frame.minY, 0), bottom = max(size.height - fold.frame.maxY, 0)
            let cw = size.width - 2 * (margin + inset)
            let topH = top - 2 * (margin + inset), botH = bottom - 2 * (margin + inset)
            VStack(spacing: 0) {
                Plate { PodLCD(size: CGSize(width: max(min(cw, topH * 1.3), 0), height: max(topH, 0))) }
                    .padding(margin).frame(height: top)
                Color.clear.frame(height: fold.frame.height)
                Plate { PodWheel(diameter: max(min(cw * 0.8, botH), 0)) }
                    .padding(margin).frame(height: bottom)
            }
        }
    }
}

private struct Plate<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(LinearGradient(colors: [theme.chassis.lighter(0.08), theme.chassisDark.lighter(0.04)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .black.opacity(0.3)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
            )
    }
}

// MARK: - LCD

private struct PodLCD: View {
    let size: CGSize
    @EnvironmentObject private var pod: PodModel
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme
    @FocusState private var filterFocused: Bool

    private let ink = Color(hex: 0x25282C)

    var body: some View {
        let s = min(max(size.width / 320, 0.75), 1.9)
        let inner = CGSize(width: max(size.width - 10, 0), height: max(size.height - 10, 0))
        let f = pod.current
        VStack(spacing: 0) {
            header(f, s)
            if f.filterOpen { filterField(f, s) }
            Group {
                if f.route == .nowPlaying { PodNowPlaying(s: s) } else { PodList(s: s) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: inner.width, height: inner.height)
        .background(theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 8 * s, style: .continuous))
        .padding(5)
        .background(Color(hex: 0x0B0C0D), in: RoundedRectangle(cornerRadius: 12 * s + 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12 * s + 2, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
        .frame(width: size.width, height: size.height)
        .onChange(of: filterFocused) { _, focused in pod.typing = focused }
        .onChange(of: f.filterOpen) { _, open in filterFocused = open }
        .onChange(of: f.id) { _, _ in filterFocused = pod.current.filterOpen }
    }

    private func header(_ f: PodModel.Frame, _ s: CGFloat) -> some View {
        ZStack {
            Text(f.title)
                .font(.system(size: 14 * s, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 54 * s)
            HStack(spacing: 8 * s) {
                if let state = player.state, state.track != nil {
                    Image(systemName: state.isPlaying ? "play.fill" : "pause.fill").font(.system(size: 11 * s))
                }
                Spacer(minLength: 0)
                if f.isFilterable {
                    Button { pod.toggleFilter() } label: {
                        Image(systemName: f.filterOpen ? "xmark.circle.fill" : "magnifyingglass")
                            .font(.system(size: 13 * s, weight: .semibold))
                            .frame(width: 26 * s, height: 26 * s)
                    }
                    .accessibilityLabel(f.filterOpen ? "Close filter" : "Filter")
                }
                Image(systemName: Self.batterySymbol).font(.system(size: 13 * s))
            }
            .padding(.horizontal, 8 * s)
        }
        .foregroundStyle(ink)
        .frame(height: 26 * s)
        .background(LinearGradient(colors: [Color(hex: 0xF8F9FB), Color(hex: 0xBFC5CE)], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottom) { Rectangle().fill(.black.opacity(0.35)).frame(height: 1) }
    }

    private func filterField(_ f: PodModel.Frame, _ s: CGFloat) -> some View {
        HStack(spacing: 6 * s) {
            Image(systemName: "magnifyingglass").font(.system(size: 12 * s)).foregroundStyle(ink.opacity(0.5))
            TextField("", text: Binding(get: { pod.current.filter }, set: { pod.setFilter($0) }),
                      prompt: Text(f.route == .search ? "Search Spotify" : "Filter").foregroundStyle(ink.opacity(0.4)))
                .font(.system(size: 14 * s))
                .foregroundStyle(ink)
                .focused($filterFocused)
                .submitLabel(.done)
                .onSubmit { filterFocused = false }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 8 * s)
        .frame(height: 28 * s)
        .background(Color.white.opacity(0.85))
        .overlay(alignment: .bottom) { Rectangle().fill(.black.opacity(0.2)).frame(height: 1) }
    }

    private static var batterySymbol: String {
        let l = UIDevice.current.batteryLevel
        guard l >= 0 else { return "battery.100" }
        switch l {
        case ..<0.15: return "battery.0"
        case ..<0.4: return "battery.25"
        case ..<0.65: return "battery.50"
        case ..<0.9: return "battery.75"
        default: return "battery.100"
        }
    }
}

private struct PodList: View {
    let s: CGFloat
    @EnvironmentObject private var pod: PodModel
    @Environment(\.theme) private var theme

    var body: some View {
        let f = pod.current
        let items = pod.visible
        let dim = theme.display.opacity(0.55)
        Group {
            if f.loading {
                ProgressView().tint(theme.display)
            } else if let error = f.error {
                Text(error).font(.system(size: 12 * s)).foregroundStyle(dim).multilineTextAlignment(.center).padding(12)
            } else if items.isEmpty {
                Text(f.route == .search && f.filter.isEmpty ? "Type to search Spotify"
                     : f.filter.isEmpty ? "No Items" : "No Matches")
                    .font(.system(size: 14 * s, weight: .medium)).foregroundStyle(dim)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                Button { pod.tap(i) } label: {
                                    PodRow(item: item, selected: i == f.selected, s: s)
                                }
                                .buttonStyle(.plain)
                                .id(item.id)
                            }
                        }
                    }
                    .onChange(of: f.selected) { _, i in
                        if items.indices.contains(i) { proxy.scrollTo(items[i].id) }
                    }
                    .onAppear {
                        if items.indices.contains(f.selected) { proxy.scrollTo(items[f.selected].id, anchor: .center) }
                    }
                }
            }
        }
        .foregroundStyle(theme.display)
    }
}

private struct PodRow: View {
    let item: PodModel.Item
    let selected: Bool
    let s: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6 * s) {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(.system(size: 15 * s, weight: .semibold)).lineLimit(1)
                if let sub = item.subtitle {
                    Text(sub).font(.system(size: 11 * s)).lineLimit(1).opacity(0.7)
                }
            }
            Spacer(minLength: 4)
            if let t = item.trailing { Text(t).font(.system(size: 13 * s, weight: .semibold)).opacity(0.8) }
            if item.chevron { Image(systemName: "chevron.right").font(.system(size: 11 * s, weight: .bold)).opacity(0.7) }
        }
        .padding(.horizontal, 10 * s)
        .frame(height: (item.subtitle == nil ? 28 : 40) * s)
        .frame(maxWidth: .infinity)
        .foregroundStyle(selected ? Color.white : theme.display)
        .background {
            if selected {
                LinearGradient(colors: [theme.accent.lighter(0.3), theme.accent.darker(0.12)], startPoint: .top, endPoint: .bottom)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct PodNowPlaying: View {
    let s: CGFloat
    @EnvironmentObject private var pod: PodModel
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if let state = player.state, let track = state.track {
                VStack(alignment: .leading, spacing: 8 * s) {
                    HStack(spacing: 10 * s) {
                        Artwork(url: track.artwork, size: 76 * s)
                        VStack(alignment: .leading, spacing: 2 * s) {
                            Marquee(text: track.name, height: 20 * s).font(.system(size: 16 * s, weight: .bold))
                            Text(track.artist).font(.system(size: 13 * s, weight: .medium)).lineLimit(1)
                            Text(track.album).font(.system(size: 12 * s)).lineLimit(1).opacity(0.65)
                        }
                    }
                    Spacer(minLength: 0)
                    if pod.showVolume, let v = pod.pendingVolume {
                        HStack(spacing: 6 * s) {
                            Image(systemName: "speaker.fill").font(.system(size: 11 * s))
                            bar(v, knob: false)
                            Image(systemName: "speaker.wave.3.fill").font(.system(size: 11 * s))
                        }
                        .frame(height: 24 * s)
                    } else {
                        SpectrumBar(columns: 24, segments: 5).frame(height: 24 * s)
                    }
                    TimelineView(.periodic(from: .now, by: 0.25)) { tl in
                        let f = pod.pendingSeek ?? state.fraction(at: tl.date)
                        let pos = Int(f * Double(track.durationMs))
                        HStack(spacing: 6 * s) {
                            Text(formatTime(pos)).font(.system(size: 11 * s, weight: .medium).monospacedDigit())
                            bar(f, knob: pod.scrubMode)
                            Text("-" + formatTime(track.durationMs - pos)).font(.system(size: 11 * s, weight: .medium).monospacedDigit())
                        }
                    }
                }
                .padding(10 * s)
            } else {
                Text("Not Playing").font(.system(size: 14 * s, weight: .medium)).opacity(0.55)
            }
        }
        .foregroundStyle(theme.display)
    }

    private func bar(_ fraction: Double, knob: Bool) -> some View {
        GeometryReader { g in
            let x = g.size.width * min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(theme.display.opacity(0.18))
                Capsule()
                    .fill(LinearGradient(colors: [theme.accent.lighter(0.3), theme.accent], startPoint: .top, endPoint: .bottom))
                    .frame(width: max(x, 0))
                if knob {
                    Circle().fill(.white).overlay(Circle().strokeBorder(theme.accent, lineWidth: 2))
                        .frame(width: 13 * s, height: 13 * s).offset(x: x - 6.5 * s)
                }
            }
            .frame(height: 7 * s).frame(maxHeight: .infinity)
        }
        .frame(height: 14 * s)
    }
}

// MARK: - Wheel

private struct PodWheel: View {
    let diameter: CGFloat
    @EnvironmentObject private var pod: PodModel
    @Environment(\.theme) private var theme

    private struct Drag {
        var inCenter: Bool
        var onRing: Bool
        var startAngle: Double
        var last: Double
        var lastTime: Date
        var accum = 0.0
        var travel = 0.0
        var scrolling = false
    }
    @State private var drag: Drag?

    private let stepAngle = 0.30   // ≈17° of rotation per row

    var body: some View {
        let d = diameter
        let dark = theme.isDark
        let label = dark ? Color(hex: 0xD9DCE0) : Color(hex: 0x8B9097)
        ZStack {
            Circle()
                .fill(LinearGradient(colors: dark ? [Color(hex: 0x3A3C40), Color(hex: 0x141517)] : [Color(hex: 0xFBFBFC), Color(hex: 0xD3D6DB)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(.black.opacity(dark ? 0.6 : 0.18), lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: d * 0.03, y: d * 0.015)
            Text("MENU").font(.system(size: d * 0.07, weight: .heavy)).tracking(d * 0.004)
                .foregroundStyle(label).offset(y: -d * 0.4)
            Image(systemName: "forward.end.fill").font(.system(size: d * 0.075)).foregroundStyle(label).offset(x: d * 0.4)
            Image(systemName: "backward.end.fill").font(.system(size: d * 0.075)).foregroundStyle(label).offset(x: -d * 0.4)
            Image(systemName: "playpause.fill").font(.system(size: d * 0.075)).foregroundStyle(label).offset(y: d * 0.4)
            Circle()
                .fill(LinearGradient(colors: dark ? [Color(hex: 0x2B2D30), Color(hex: 0x0E0F10)] : [Color(hex: 0xF4F5F7), Color(hex: 0xC9CDD3)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(.black.opacity(dark ? 0.7 : 0.2), lineWidth: 1))
                .frame(width: d * 0.38, height: d * 0.38)
        }
        .frame(width: d, height: d)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged(changed)
                .onEnded(ended)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Click wheel")
        .accessibilityHint("Swipe up or down to scroll the list")
        .accessibilityAdjustableAction { dir in pod.wheelTick(dir == .increment ? 1 : -1, speed: 0) }
        .accessibilityAction(named: "Select") { pod.press(.center) }
        .accessibilityAction(named: "Menu") { pod.press(.menu) }
        .accessibilityAction(named: "Next track") { pod.press(.next) }
        .accessibilityAction(named: "Previous track") { pod.press(.previous) }
        .accessibilityAction(named: "Play or pause") { pod.press(.playPause) }
    }

    private func polar(_ p: CGPoint) -> (r: Double, a: Double) {
        let dx = p.x - diameter / 2, dy = p.y - diameter / 2
        return (hypot(dx, dy), atan2(dy, dx))
    }

    private func changed(_ v: DragGesture.Value) {
        if drag == nil {
            let (r, a) = polar(v.startLocation)
            drag = Drag(inCenter: r < diameter * 0.19, onRing: r <= diameter / 2, startAngle: a, last: a, lastTime: v.time)
        }
        guard var d = drag, d.onRing, !d.inCenter else { return }
        let (r, a) = polar(v.location)
        guard r > diameter * 0.1 else { return }      // the angle is unstable at the centre
        var delta = a - d.last
        if delta > .pi { delta -= 2 * .pi } else if delta < -.pi { delta += 2 * .pi }
        let dt = max(v.time.timeIntervalSince(d.lastTime), 0.001)
        d.last = a
        d.lastTime = v.time
        d.travel += abs(delta) * r
        if d.travel > 10 { d.scrolling = true }       // moved enough that this is a spin, not a tap
        if d.scrolling {
            d.accum += delta
            let whole = Int(d.accum / stepAngle)
            if whole != 0 {
                pod.wheelTick(whole, speed: abs(delta) / dt)
                d.accum -= Double(whole) * stepAngle
            }
        }
        drag = d
    }

    private func ended(_ v: DragGesture.Value) {
        defer { drag = nil }
        guard let d = drag, d.onRing, !d.scrolling else { return }
        if d.inCenter { pod.press(.center); return }
        // 0° = straight up, clockwise.
        var deg = (d.startAngle + .pi / 2) * 180 / .pi
        deg = deg.truncatingRemainder(dividingBy: 360)
        if deg < 0 { deg += 360 }
        switch deg {
        case 45..<135: pod.press(.next)
        case 135..<225: pod.press(.playPause)
        case 225..<315: pod.press(.previous)
        default: pod.press(.menu)
        }
    }
}
