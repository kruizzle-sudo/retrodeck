import Foundation
import SwiftUI

@MainActor
final class PlayerStore: ObservableObject {
    @Published private(set) var state: PlaybackState?
    @Published private(set) var upNext: [Track] = []
    @Published private(set) var notice: String?

    var onSignedOut: (() -> Void)?

    private var service: MusicService?
    private var pollTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var lastQueueURI: String?
    private var backoffUntil = Date.distantPast

    // MARK: Lifecycle

    func attach(_ service: MusicService) {
        stopPolling()
        self.service = service
        state = nil
        upNext = []
        lastQueueURI = nil
        startPolling()
    }

    func detach() {
        stopPolling()
        service = nil
        state = nil
        upNext = []
    }

    func startPolling() {
        guard service != nil, pollTask == nil else { return }
        pollTask = Task { [weak self] in await self?.pollLoop() }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            if Date() >= backoffUntil { await refresh() }
            var delay: Double = state?.isPlaying == true ? 2.5 : 5
            if let s = state, s.isPlaying, let t = s.track, t.durationMs > 0 {
                // Re-poll right after the track ends so the next song appears promptly.
                let remaining = Double(t.durationMs - s.position(at: Date())) / 1000
                if remaining > 0 { delay = min(delay, remaining + 0.4) }
            }
            try? await Task.sleep(for: .seconds(max(0.5, delay)))
        }
    }

    func refresh() async {
        guard let service else { return }
        do {
            let s = try await service.playback()
            state = s
            if s?.track?.uri != lastQueueURI {
                lastQueueURI = s?.track?.uri
                await loadQueue()
            }
        } catch {
            handle(error)
        }
    }

    private func loadQueue() async {
        guard let service else { return }
        upNext = (try? await service.queue()) ?? []
    }

    // MARK: Commands

    func togglePlay() {
        guard let s = state else { run { try await $0.resume() }; return }
        let playing = s.isPlaying
        run(optimistic: { st in
            st.progressMs = st.position(at: Date())
            st.fetchedAt = Date()
            st.isPlaying.toggle()
        }) { playing ? try await $0.pause() : try await $0.resume() }
    }

    func next() { run { try await $0.next() } }
    func previous() { run { try await $0.previous() } }

    func seek(fraction: Double) {
        guard let t = state?.track else { return }
        let ms = Int(Double(t.durationMs) * min(max(fraction, 0), 1))
        run(optimistic: { st in st.progressMs = ms; st.fetchedAt = Date() }) { try await $0.seek(toMs: ms) }
    }

    func setVolume(_ fraction: Double) {
        let pct = Int((min(max(fraction, 0), 1) * 100).rounded())
        run(optimistic: { $0.volumePercent = pct }) { try await $0.setVolume(pct) }
    }

    func toggleShuffle() {
        let on = !(state?.shuffle ?? false)
        run(optimistic: { $0.shuffle = on }) { try await $0.setShuffle(on) }
    }

    func cycleRepeat() {
        let mode = (state?.repeatMode ?? .off).next
        run(optimistic: { $0.repeatMode = mode }) { try await $0.setRepeat(mode) }
    }

    func play(_ track: Track, in crate: Crate?, siblings: [Track]) {
        run { try await $0.play(track: track, context: crate, siblings: siblings) }
    }

    func play(crate: Crate) {
        run { try await $0.play(crate: crate) }
    }

    func enqueue(_ track: Track) {
        run { try await $0.addToQueue(track) }
        lastQueueURI = nil   // force a queue reload on the next poll
        showNotice("Added “\(track.name)” to the queue")
    }

    private func run(optimistic: ((inout PlaybackState) -> Void)? = nil,
                     _ op: @escaping (MusicService) async throws -> Void) {
        guard let service else { return }
        if let optimistic, var s = state {
            optimistic(&s)
            state = s
        }
        Task {
            do {
                try await op(service)
                try? await Task.sleep(for: .milliseconds(500))
            } catch {
                handle(error)
            }
            await refresh()
        }
    }

    // MARK: Errors

    func handle(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        switch error {
        case ServiceError.unauthorized:
            onSignedOut?()
        case ServiceError.rateLimited(let secs):
            backoffUntil = Date().addingTimeInterval(Double(secs))
            showNotice(error.localizedDescription)
        case is URLError:
            showNotice("Offline — retrying…")
        default:
            showNotice(error.localizedDescription)
        }
    }

    func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { notice = nil }
        }
    }
}
