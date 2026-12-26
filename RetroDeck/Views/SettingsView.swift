import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var themes: ThemeStore
    @EnvironmentObject private var spectrum: SpectrumEngine
    @EnvironmentObject private var sfx: SFXEngine
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    section("Theme") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                            ForEach(Theme.all) { t in
                                ThemeCard(theme: t, selected: t.id == themes.currentID)
                                    .onTapGesture { withAnimation(.easeInOut(duration: 0.25)) { themes.currentID = t.id } }
                                    .accessibilityAddTraits(t.id == themes.currentID ? [.isButton, .isSelected] : .isButton)
                            }
                        }
                    }

                    section("Sound bar") {
                        VStack(alignment: .leading, spacing: 12) {
                            SpectrumBar(columns: 24).frame(height: 64).padding(10).recessed(theme)
                            Picker("Style", selection: $spectrum.barStyle) {
                                ForEach(SpectrumEngine.BarStyle.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)

                            Picker("Source", selection: $spectrum.source) {
                                ForEach(SpectrumEngine.Source.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)

                            Text(spectrum.source == .microphone
                                 ? "Analyses what the microphone hears, so it reacts to the real audio when Spotify plays through the speaker. It cannot hear headphones or Bluetooth speakers."
                                 : "Spotify doesn't expose its audio to other apps, so this groove is generated from the track's playback position. It stays in step with play, pause and seek, but it isn't the song's actual spectrum.")
                                .font(.footnote).foregroundStyle(theme.inkDim)
                            if let status = spectrum.micStatus {
                                Text(status).font(.footnote).foregroundStyle(theme.accent)
                            } else if spectrum.micFallback {
                                Text("Hearing nothing (headphones or silence), so the simulated groove is standing in.")
                                    .font(.footnote).foregroundStyle(theme.accent)
                            }

                            if spectrum.source == .simulated {
                                VStack(alignment: .leading, spacing: 4) {
                                    LabeledContent("Sync offset", value: "\(spectrum.syncOffsetMs > 0 ? "+" : "")\(spectrum.syncOffsetMs) ms")
                                    Slider(value: Binding(get: { Double(spectrum.syncOffsetMs) },
                                                          set: { spectrum.syncOffsetMs = Int(($0 / 10).rounded()) * 10 }),
                                           in: -300...300)
                                    Text("Bluetooth speakers and headphones delay the sound. Nudge until the kicks land with the bars.")
                                        .font(.footnote).foregroundStyle(theme.inkDim)
                                }
                            }
                        }
                    }

                    section("Sound effects") {
                        VStack(alignment: .leading, spacing: 10) {
                            PadStrip()
                            LabeledContent("Pad volume", value: "\(Int(sfx.volume * 100))%")
                            Slider(value: $sfx.volume, in: 0...1)
                            if let error = sfx.error { Text(error).font(.footnote).foregroundStyle(theme.accent) }
                            Text("Pads play over Spotify and move the sound bar.").font(.footnote).foregroundStyle(theme.inkDim)
                        }
                    }

                    section("Spotify") {
                        VStack(alignment: .leading, spacing: 10) {
                            LabeledContent("Account", value: app.userName ?? (app.session == .demo ? "Demo mode" : "—"))
                            Button(role: .destructive) { app.signOut() } label: {
                                Text(app.session == .demo ? "Exit demo" : "Sign out").frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(KeyStyle())
                            Text("Audio plays in the Spotify app; RetroDeck controls it. Premium is required for playback control.")
                                .font(.footnote).foregroundStyle(theme.inkDim)
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Settings")
            .background(SurfaceView())
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.system(size: 12, weight: .heavy)).tracking(2).foregroundStyle(theme.inkDim)
            content().foregroundStyle(theme.ink)
        }
    }
}

private struct ThemeCard: View {
    let theme: Theme
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                ZStack {
                    Circle().fill(theme.vinyl)
                    Circle().fill(LinearGradient(colors: [theme.labelA, theme.labelB], startPoint: .topLeading, endPoint: .bottomTrailing)).padding(14)
                }
                .frame(width: 52, height: 52)
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<6, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(theme.meter[min(i / 2, 2)])
                            .frame(width: 6, height: CGFloat([14, 26, 38, 30, 20, 34][i]))
                    }
                }
                .frame(height: 40, alignment: .bottom)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.panel, in: RoundedRectangle(cornerRadius: 8))
            Text(theme.name).font(.system(size: 14, weight: .bold, design: theme.fontDesign)).foregroundStyle(theme.ink)
            Text(theme.tagline).font(.system(size: 11, design: theme.fontDesign)).foregroundStyle(theme.inkDim).lineLimit(2)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [theme.chassis, theme.chassisDark], startPoint: .top, endPoint: .bottom))
        )
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(selected ? theme.accent : .white.opacity(0.2), lineWidth: selected ? 3 : 1))
        .contentShape(Rectangle())
    }
}
