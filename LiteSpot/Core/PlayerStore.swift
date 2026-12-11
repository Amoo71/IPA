import Foundation
import Observation
import UIKit

/// Holds the playback state. Polls only while the app is in the foreground
/// (3 s while playing, 10 s while paused) and stops completely in the background.
@MainActor
@Observable
final class PlayerStore {
    var state: PlaybackState?
    var fetchedAt = Date()
    var devices: [SDevice] = []
    var showDevices = false
    var lastError: String?

    @ObservationIgnored private let api: SpotifyAPI
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// A play request that failed because no device was active; re-run once a device is chosen.
    @ObservationIgnored private var pending: ((String?) async throws -> Void)?

    init(api: SpotifyAPI) { self.api = api }

    var track: STrack? { state?.item }
    var isPlaying: Bool { state?.isPlaying ?? false }

    func progress(at date: Date) -> Int {
        guard let s = state else { return 0 }
        guard s.isPlaying else { return s.progressMs }
        let p = s.progressMs + Int(date.timeIntervalSince(fetchedAt) * 1000)
        return min(p, s.item?.durationMs ?? p)
    }

    // MARK: Polling

    func startPolling() {
        guard pollTask == nil, api.auth.isLoggedIn else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                var delay: Double = self.isPlaying ? 3 : 10
                // If the song ends before the next tick, refresh right after it ends.
                if let s = self.state, s.isPlaying, let d = s.item?.durationMs {
                    let left = Double(d - self.progress(at: Date())) / 1000
                    if left > 0 { delay = min(delay, left + 0.4) }
                }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func refresh() async {
        do {
            let s = try await api.playbackState()
            state = s
            fetchedAt = Date()
        } catch {
            // silent: network hiccups shouldn't spam the user
        }
    }

    func loadDevices() async {
        do { devices = try await api.devices() } catch { lastError = error.localizedDescription }
    }

    func openDevices() {
        showDevices = true
        Task { await loadDevices() }
    }

    // MARK: Commands

    private func perform(retryWith action: ((String?) async throws -> Void)? = nil, _ op: () async throws -> Void) async {
        do {
            try await op()
            try? await Task.sleep(for: .milliseconds(400))
            await refresh()
        } catch let e as APIError where e.isNoDevice {
            pending = action
            openDevices()
        } catch let e as APIError where e.status == 403 {
            lastError = "Spotify hat den Befehl abgelehnt (\(e.message)). Für das Steuern der Wiedergabe brauchst du Spotify Premium."
        } catch {
            lastError = error.localizedDescription
        }
    }

    func play(context: String? = nil, uris: [String]? = nil, offsetURI: String? = nil) async {
        let action: (String?) async throws -> Void = { [api] device in
            try await api.play(context: context, uris: uris, offsetURI: offsetURI, deviceID: device)
        }
        await perform(retryWith: action) { try await action(nil) }
    }

    func playShuffled(context: String) async {
        try? await api.shuffle(true)
        await play(context: context)
    }

    func togglePlay() async {
        guard var s = state else { openDevices(); return }
        let wasPlaying = s.isPlaying
        s.progressMs = progress(at: Date())
        s.isPlaying.toggle()
        state = s
        fetchedAt = Date()
        await perform(retryWith: wasPlaying ? nil : { [api] d in try await api.resume(deviceID: d) }) {
            if wasPlaying { try await api.pause() } else { try await api.resume() }
        }
    }

    func next() async { await perform { try await api.next() } }

    func previous() async {
        if progress(at: Date()) > 4000 { await seek(0) } else { await perform { try await api.previous() } }
    }

    func seek(_ ms: Int) async {
        if var s = state { s.progressMs = ms; state = s; fetchedAt = Date() }
        await perform { try await api.seek(ms) }
    }

    func toggleShuffle() async {
        let on = !(state?.shuffleState ?? false)
        state?.shuffleState = on
        await perform { try await api.shuffle(on) }
    }

    func cycleRepeat() async {
        let next: String
        switch state?.repeatState ?? "off" {
        case "off": next = "context"
        case "context": next = "track"
        default: next = "off"
        }
        state?.repeatState = next
        await perform { try await api.repeatMode(next) }
    }

    func setVolume(_ v: Int) async {
        do { try await api.volume(v) } catch { lastError = error.localizedDescription }
    }

    func select(_ device: SDevice) async {
        guard let id = device.id else { return }
        showDevices = false
        if let action = pending {
            pending = nil
            await perform { try await action(id) }
        } else {
            await perform { try await api.transfer(to: id, play: isPlaying) }
        }
    }

    func openSpotifyApp() {
        if let url = URL(string: "spotify:") { UIApplication.shared.open(url) }
    }
}
