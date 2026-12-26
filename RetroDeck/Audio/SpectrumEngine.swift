import Foundation
import AVFoundation
import SwiftUI

struct SpectrumFrame {
    var bands: [Float]
    var peaks: [Float]
    var kick: Float
    var bass: Float
    var treble: Float
    var level: Float

    static let silent = SpectrumFrame(bands: Array(repeating: 0, count: SpectrumEngine.bandCount),
                                      peaks: Array(repeating: 0, count: SpectrumEngine.bandCount),
                                      kick: 0, bass: 0, treble: 0, level: 0)

    /// Resample to `n` columns, keeping the max of each group so peaks survive.
    func resampled(_ n: Int) -> (bands: [Float], peaks: [Float]) {
        let c = bands.count
        guard n != c, n > 0 else { return (bands, peaks) }
        var b = [Float](repeating: 0, count: n), p = b
        for i in 0..<n {
            let lo = i * c / n
            let hi = max(lo + 1, (i + 1) * c / n)
            b[i] = bands[lo..<min(hi, c)].max() ?? 0
            p[i] = peaks[lo..<min(hi, c)].max() ?? 0
        }
        return (b, p)
    }
}

/// Spotify exposes neither PCM nor (for new apps) audio analysis, so the bar is fed from either:
///  - `.microphone`: real FFT of what the phone's mic hears (works when Spotify plays through speakers), or
///  - `.simulated`: a deterministic groove locked to the track's playback position.
@MainActor
final class SpectrumEngine: ObservableObject {
    enum Source: String, CaseIterable, Identifiable {
        case simulated, microphone
        var id: String { rawValue }
        var title: String { self == .simulated ? "Simulated" : "Microphone" }
    }

    enum BarStyle: String, CaseIterable, Identifiable {
        case led, smooth, mirror
        var id: String { rawValue }
        var title: String {
            switch self { case .led: "LED"; case .smooth: "Solid"; case .mirror: "Mirror" }
        }
    }

    nonisolated static let bandCount = 24

    @Published var source: Source {
        didSet { UserDefaults.standard.set(source.rawValue, forKey: "spectrum.source"); reconfigure() }
    }
    @Published var barStyle: BarStyle {
        didSet { UserDefaults.standard.set(barStyle.rawValue, forKey: "spectrum.style") }
    }
    /// Delay (ms) between what Spotify reports and what you hear; Bluetooth speakers add ~100–250 ms.
    @Published var syncOffsetMs: Int {
        didSet { UserDefaults.standard.set(syncOffsetMs, forKey: "spectrum.offset") }
    }
    @Published private(set) var micStatus: String?
    /// True while Microphone mode hears nothing (headphones, silence) and the simulated groove stands in.
    @Published private(set) var micFallback = false

    weak var sfx: SFXEngine?

    private let mic = MicCapture()
    private var active = true
    private var cached = SpectrumFrame.silent
    private var lastTime = Date.distantPast
    private var smoothed = [Float](repeating: 0, count: SpectrumEngine.bandCount)
    private var peaks = [Float](repeating: 0, count: SpectrumEngine.bandCount)
    private var micPeak: Float = 0.3
    private var silentFor: Double = 0
    private var prevBass: Float = 0
    private var kickEnv: Float = 0

    init() {
        let d = UserDefaults.standard
        source = Source(rawValue: d.string(forKey: "spectrum.source") ?? "") ?? .simulated
        barStyle = BarStyle(rawValue: d.string(forKey: "spectrum.style") ?? "") ?? .led
        syncOffsetMs = d.integer(forKey: "spectrum.offset")
        reconfigure()
    }

    func setActive(_ on: Bool) {
        active = on
        reconfigure()
    }

    private func reconfigure() {
        guard source == .microphone, active else {
            mic.stop()
            micStatus = nil
            return
        }
        Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                micStatus = "Microphone access denied. Enable it in Settings › RetroDeck. Showing simulated bars."
                return
            }
            guard source == .microphone, active else { return }
            do {
                try mic.start()
                micStatus = nil
            } catch {
                micStatus = "Microphone unavailable (\(error.localizedDescription)). Showing simulated bars."
            }
        }
    }

    /// Cheap to call from several views per tick: recomputes at most ~120×/s and shares the result.
    func frame(at date: Date, playback: PlaybackState?) -> SpectrumFrame {
        let dt = date.timeIntervalSince(lastTime)
        if dt >= 0, dt < 1.0 / 120 { return cached }
        lastTime = date
        let step = Float(min(max(dt, 1.0 / 120), 0.1))

        let simDate = date.addingTimeInterval(Double(syncOffsetMs) / 1000)
        var target: [Float]
        var kick: Float
        var usingMic = false

        if source == .microphone, mic.isRunning {
            let raw = mic.latest
            let peak = raw.max() ?? 0
            silentFor = peak < 0.08 ? silentFor + Double(step) : 0
            if silentFor < 2 {
                usingMic = true
                // Auto-gain: quiet playback still fills the bar, loud playback doesn't pin it.
                micPeak = max(peak, micPeak - step * 0.04)
                let gain = min(max(0.8 / max(micPeak, 0.2), 1), 2.5)
                target = raw.map { min($0 * gain, 1) }
                // Kick = rise in low-band energy (onset), not its level.
                let bass = (raw[0..<4].reduce(0, +) / 4) * gain
                kickEnv = max(kickEnv - step * 5, min(max(bass - prevBass, 0) * 6, 1))
                prevBass = bass
                kick = kickEnv
            } else {
                (target, kick) = Self.simulate(at: simDate, playback: playback)
            }
        } else {
            silentFor = 0
            (target, kick) = Self.simulate(at: simDate, playback: playback)
        }

        if let fx = sfx?.latestBands {
            for i in 0..<Self.bandCount { target[i] = max(target[i], fx[i]) }
            kick = max(kick, fx[0..<4].reduce(0, +) / 4)
        }

        let fallback = source == .microphone && mic.isRunning && !usingMic
        if fallback != micFallback { Task { micFallback = fallback } }

        let attack = 1 - exp(-step * 60), release = 1 - exp(-step * 8)
        for i in 0..<Self.bandCount {
            let cur = smoothed[i]
            smoothed[i] = cur + (target[i] - cur) * (target[i] > cur ? attack : release)
            peaks[i] = max(smoothed[i], peaks[i] - step * 0.55)
        }
        let n = Float(Self.bandCount)
        cached = SpectrumFrame(bands: smoothed, peaks: peaks, kick: kick,
                               bass: smoothed[0..<6].reduce(0, +) / 6,
                               treble: smoothed[14...].reduce(0, +) / (n - 14),
                               level: smoothed.reduce(0, +) / n)
        return cached
    }

    // MARK: Simulated groove

    private static func fnv(_ s: String) -> UInt64 {
        s.utf8.reduce(14695981039346656037) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }

    /// Kick on every beat, snare on 2 & 4, hats on eighths, plus slow per-band motion.
    /// Driven by the interpolated playback position so seeks and pauses stay in step.
    static func simulate(at date: Date, playback: PlaybackState?) -> ([Float], Float) {
        let zeros = [Float](repeating: 0, count: bandCount)
        guard let p = playback, p.isPlaying, let track = p.track else { return (zeros, 0) }
        let pos = Double(p.position(at: date)) / 1000
        let seed = fnv(track.uri)
        let bpm = 84 + Double(seed % 77)
        let beat = pos * bpm / 60
        func fract(_ x: Double) -> Double { x - floor(x) }
        let kick = exp(-fract(beat) * 5.5)
        let snare = exp(-fract((beat + 1) / 2) * 7)
        let hat = exp(-fract(beat * 2) * 9)
        let energy = 0.8 + 0.2 * sin(pos * 0.11 + Double(seed % 17))
        let phase = Double(seed % 13)

        var out = zeros
        for k in 0..<bandCount {
            let x = Double(k) / Double(bandCount - 1)
            let bassW = exp(-pow(x / 0.22, 2))
            let midW = exp(-pow((x - 0.45) / 0.2, 2))
            let hiW = exp(-pow((x - 0.85) / 0.22, 2))
            let wobble = 0.5 + 0.5 * sin(pos * (1.7 + 0.37 * Double(k)) + phase + Double(k) * 1.3)
            let v = 0.08 + 0.74 * kick * bassW + 0.5 * snare * midW + 0.42 * hat * hiW
                + 0.24 * wobble * (0.35 + 0.65 * (1 - x))
            out[k] = Float(min(max(v * energy, 0), 1))
        }
        return (out, Float(kick))
    }
}

// MARK: - Microphone

final class MicCapture {
    private let engine = AVAudioEngine()
    private let analyzer = BandAnalyzer(bandCount: SpectrumEngine.bandCount)
    private(set) var isRunning = false

    var latest: [Float] { analyzer.latest }

    func start() throws {
        guard !isRunning else { return }
        try AppAudioSession.activate()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "RetroDeck", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "no input device"])
        }
        let analyzer = self.analyzer
        let rate = format.sampleRate
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let ch = buffer.floatChannelData?[0] else { return }
            analyzer.feed(ch, count: Int(buffer.frameLength), sampleRate: rate)
        }
        engine.prepare()
        try engine.start()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        analyzer.reset()
        isRunning = false
    }
}
