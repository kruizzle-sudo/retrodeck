import SwiftUI
import Combine
import AuthenticationServices

@main
struct RetroDeckApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.player)
                .environmentObject(model.spectrum)
                .environmentObject(model.themes)
                .environmentObject(model.sfx)
        }
        .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(phase) }
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Session { case signedOut, spotify, demo }

    @Published private(set) var session: Session = .signedOut
    @Published private(set) var userName: String?

    let auth = SpotifyAuth()
    let player = PlayerStore()
    let spectrum = SpectrumEngine()
    let themes = ThemeStore()
    let sfx = SFXEngine()
    private(set) var service: MusicService?
    private var authObservation: AnyCancellable?

    init() {
        // SwiftUI only observes AppModel; without this, saving the Client ID never re-enables Connect.
        authObservation = auth.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        spectrum.sfx = sfx
        player.onSignedOut = { [weak self] in self?.signOut() }
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "sfx"), let pad = SFXPad(rawValue: name) {
            Task { try? await Task.sleep(for: .seconds(2.5)); sfx.trigger(pad) }   // launch with `-sfx airhorn`
        }
        #endif
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            startDemo()
        } else if auth.isSignedIn {
            startSpotify()
        }
    }

    func startSpotify() {
        let s = SpotifyWebService(auth: auth)
        service = s
        session = .spotify
        player.attach(s)
        Task { userName = try? await s.profileName() }
    }

    func startDemo() {
        let s = DemoService()
        service = s
        session = .demo
        userName = nil
        player.attach(s)
    }

    func signOut() {
        player.detach()
        auth.signOut()
        service = nil
        userName = nil
        session = .signedOut
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        if phase == .active {
            player.startPolling()
            spectrum.setActive(true)
        } else {
            player.stopPolling()
            spectrum.setActive(false)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var themes: ThemeStore
    @EnvironmentObject private var player: PlayerStore

    var body: some View {
        let theme = themes.current
        Group {
            #if DEBUG
            if let pose = DuoHarness.Pose.fromLaunchArguments, app.session != .signedOut {
                DuoHarness(pose: pose)
            } else {
                sessionContent
            }
            #else
            sessionContent
            #endif
        }
        .overlay(alignment: .top) {
            if let notice = player.notice {
                Text(notice)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(theme.panel, in: Capsule())
                    .foregroundStyle(theme.display)
                    .overlay(Capsule().strokeBorder(theme.display.opacity(0.4)))
                    .padding(.top, 8).padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(.spring(duration: 0.35), value: player.notice)
        .environment(\.theme, theme)
        .fontDesign(theme.fontDesign)
        .tint(theme.accent)
        .preferredColorScheme(theme.isDark ? .dark : .light)
    }
}

extension RootView {
    @ViewBuilder fileprivate var sessionContent: some View {
        switch app.session {
        case .signedOut: SignInView()
        case .spotify, .demo: MainTabs()
        }
    }
}

#if DEBUG
/// Renders the deck screen at an iPhone Duo pose's real usable size (measured in Apple's simulator:
/// 84 pt status column on the right, 34 pt home-indicator inset at the bottom, 40 pt crease).
/// Launch with `-duo outer|outerLandscape|inner|innerBook|innerPortrait|innerLaptop`.
struct DuoHarness: View {
    enum Pose: String {
        case outer, outerLandscape, inner, innerBook, innerPortrait, innerLaptop

        static var fromLaunchArguments: Pose? {
            UserDefaults.standard.string(forKey: "duo").flatMap(Pose.init(rawValue:))
        }

        var size: CGSize {
            switch self {
            case .outer: CGSize(width: 382, height: 644)             // 466×678 window
            case .outerLandscape: CGSize(width: 594, height: 432)    // 678×466 window
            case .inner, .innerBook: CGSize(width: 867, height: 635) // 951×669 window
            case .innerPortrait, .innerLaptop: CGSize(width: 585, height: 917) // 669×951 window
            }
        }

        /// Crease in content coordinates; the window centre is offset from the content centre by the status column.
        var fold: FoldInfo? {
            switch self {
            case .inner: FoldInfo(frame: CGRect(x: 455.5, y: 0, width: 40, height: 635), isActive: false)
            case .innerBook: FoldInfo(frame: CGRect(x: 455.5, y: 0, width: 40, height: 635), isActive: true)
            case .innerLaptop: FoldInfo(frame: CGRect(x: 0, y: 455.5, width: 585, height: 40), isActive: true)
            default: nil
            }
        }
    }

    let pose: Pose

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            DeckScreen()
                .environment(\.foldOverride, pose.fold)
                .frame(width: pose.size.width, height: pose.size.height)
                .clipped()
                .overlay {
                    if let fold = pose.fold {
                        Rectangle()
                            .fill(Color.red.opacity(fold.isActive ? 0.35 : 0.12))
                            .frame(width: fold.frame.width, height: fold.frame.height)
                            .position(x: fold.frame.midX, y: fold.frame.midY)
                            .allowsHitTesting(false)
                    }
                }
                .border(Color.red.opacity(0.6))
        }
    }
}
#endif

struct MainTabs: View {
    private enum Tab: String { case deck, crate, search, settings }

    @Environment(\.theme) private var theme
    @State private var tab: Tab = {
        #if DEBUG
        UserDefaults.standard.string(forKey: "tab").flatMap(Tab.init(rawValue:)) ?? .deck
        #else
        .deck
        #endif
    }()

    var body: some View {
        TabView(selection: $tab) {
            DeckScreen()
                .tabItem { Label("Deck", systemImage: "opticaldisc") }
                .tag(Tab.deck)
            LibraryView()
                .tabItem { Label("Crate", systemImage: "square.stack.fill") }
                .tag(Tab.crate)
            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag(Tab.search)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
                .tag(Tab.settings)
        }
        .toolbarBackground(theme.chassisDark, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }
}

struct SignInView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var busy = false
    @State private var error: String?
    @State private var clientIDDraft = ""

    var body: some View {
        ZStack {
            SurfaceView()
            // One stable ScrollView: swapping views when the keyboard shrinks the height
            // (ViewThatFits) rebuilds the TextField and drops focus before anything can be typed.
            GeometryReader { geo in
                ScrollView {
                    content
                        .frame(maxWidth: 460)
                        .padding(24)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    private var canSaveClientID: Bool {
        clientIDDraft.trimmingCharacters(in: .whitespacesAndNewlines).count >= 16
    }

    private var content: some View {
        VStack(spacing: 18) {
            Image(systemName: "opticaldisc").font(.system(size: 64)).foregroundStyle(theme.accent)
            Text("RETRODECK").font(.system(size: 30, weight: .black)).tracking(6).foregroundStyle(theme.ink)
            Text("A pair of decks for your Spotify.").foregroundStyle(theme.inkDim)

            Button { Task { await connect(via: .spotify) } } label: {
                HStack {
                    if busy { ProgressView().tint(.white) }
                    Text("Connect Spotify").font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(KeyStyle(prominent: true))
            .disabled(busy || !app.auth.isConfigured)

            Button { Task { await connect(via: .facebook) } } label: {
                Label("Continue with Facebook", systemImage: "person.crop.circle.badge.checkmark")
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(KeyStyle())
            .disabled(busy || !app.auth.isConfigured)

            Button { app.startDemo() } label: {
                Text("Try demo mode").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(KeyStyle())

            if !app.auth.isConfigured {
                VStack(spacing: 8) {
                    Text("Paste your Spotify Client ID from developer.spotify.com/dashboard. Add \(SpotifyAuth.redirectURI) as a redirect URI there, and add your Spotify account under User Management.")
                        .font(.footnote).foregroundStyle(theme.accent).multilineTextAlignment(.center)
                    HStack {
                        TextField("", text: $clientIDDraft, prompt: Text("Client ID").foregroundStyle(theme.display.opacity(0.45)))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit { if canSaveClientID { app.auth.setClientID(clientIDDraft) } }
                            .font(.system(.body, design: .monospaced))
                            .padding(10).recessed(theme).foregroundStyle(theme.display)
                        Button { app.auth.setClientID(clientIDDraft) } label: {
                            Text("Save").frame(width: 80, height: 44)
                        }
                        .buttonStyle(KeyStyle())
                        .disabled(!canSaveClientID)
                    }
                }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(theme.accent).multilineTextAlignment(.center)
            }
            Text("Facebook sign-in uses your Spotify account's Facebook link. Spotify Premium is required to control playback.")
                .font(.footnote).foregroundStyle(theme.inkDim).multilineTextAlignment(.center)
        }
    }

    private func connect(via route: SpotifyAuth.LoginRoute) async {
        busy = true
        defer { busy = false }
        do {
            let url = try app.auth.authorizationURL(via: route)
            let callback = try await webAuth.authenticate(using: url, callbackURLScheme: SpotifyAuth.callbackScheme)
            try await app.auth.complete(callback: callback)
            app.startSpotify()
            error = nil
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
