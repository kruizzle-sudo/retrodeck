import Foundation
import AVFoundation
import UIKit

enum AppAudioSession {
    /// One shared configuration for pads (output) and the microphone analyser (input).
    /// `mixWithOthers` keeps Spotify playing underneath the effects.
    static func activate() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .default,
                          options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try s.setActive(true)
    }
}

enum SFXPad: String, CaseIterable, Identifiable {
    case airhorn, scratch, siren, laser, brake, boom, clap, riser
    var id: String { rawValue }

    var title: String {
        switch self {
        case .airhorn: "AIRHORN"
        case .scratch: "SCRATCH"
        case .siren: "SIREN"
        case .laser: "LASER"
        case .brake: "BRAKE"
        case .boom: "BOOM"
        case .clap: "CLAP"
        case .riser: "RISER"
        }
    }

    var symbol: String {
        switch self {
        case .airhorn: "megaphone.fill"
        case .scratch: "arrow.left.arrow.right"
        case .siren: "light.beacon.max.fill"
        case .laser: "bolt.fill"
        case .brake: "gobackward"
        case .boom: "burst.fill"
        case .clap: "hands.clap.fill"
        case .riser: "arrow.up.right"
        }
    }
}

/// Plays the pads over Spotify and exposes their spectrum so the sound bar reacts to them too.
@MainActor
final class SFXEngine: ObservableObject {
    @Published private(set) var active: Set<SFXPad> = []
    @Published var volume: Double {
        didSet { UserDefaults.standard.set(volume, forKey: "sfx.volume"); engine.mainMixerNode.outputVolume = Float(volume) }
    }
    @Published private(set) var error: String?

    private let engine = AVAudioEngine()
    private let analyzer = BandAnalyzer(bandCount: SpectrumEngine.bandCount)
    private var nodes: [SFXPad: AVAudioPlayerNode] = [:]
    private var buffers: [SFXPad: AVAudioPCMBuffer] = [:]
    private var idleTask: Task<Void, Never>?
    private let haptic = UIImpactFeedbackGenerator(style: .heavy)

    var latestBands: [Float] { analyzer.latest }

    init() {
        let stored = UserDefaults.standard.object(forKey: "sfx.volume") as? Double
        volume = stored ?? 0.9
        engine.mainMixerNode.outputVolume = Float(volume)
        Task.detached(priority: .utility) {
            let rendered = SFXPad.allCases.map { ($0, SFXSynth.render($0)) }
            await MainActor.run { [weak self] in self?.install(rendered) }
        }
    }

    private func install(_ rendered: [(SFXPad, [Float])]) {
        let format = AVAudioFormat(standardFormatWithSampleRate: SFXSynth.rate, channels: 1)!
        for (pad, samples) in rendered {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { continue }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            nodes[pad] = node
            buffers[pad] = buffer
        }
        let analyzer = self.analyzer
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            guard let ch = buffer.floatChannelData?[0] else { return }
            analyzer.feed(ch, count: Int(buffer.frameLength), sampleRate: buffer.format.sampleRate)
        }
    }

    func trigger(_ pad: SFXPad) {
        guard let node = nodes[pad], let buffer = buffers[pad] else { return }
        do {
            try AppAudioSession.activate()
            if !engine.isRunning { try engine.start() }
        } catch {
            self.error = "Can't play effects: \(error.localizedDescription)"
            return
        }
        error = nil
        node.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        node.play()
        haptic.impactOccurred()

        let length = Double(buffer.frameLength) / SFXSynth.rate
        active.insert(pad)
        Task {
            try? await Task.sleep(for: .seconds(length))
            active.remove(pad)
        }
        idleTask?.cancel()
        idleTask = Task {
            try? await Task.sleep(for: .seconds(length + 1.0))
            guard !Task.isCancelled, active.isEmpty else { return }
            engine.stop()
            analyzer.reset()
        }
    }
}
