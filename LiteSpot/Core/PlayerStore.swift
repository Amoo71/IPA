import Foundation
import Observation
import UIKit

/// Holds the playback state.
/// - Built-in engine active: event driven (refresh on every engine event) + a slow 15 s safety poll.
/// - Other device: polls 3 s while playing, 10 s while paused.
/// - Nothing at all while the app is in the background and the engine isn't playing.
@MainActor
@Observable
final class PlayerStore {
    enum RemoteAction { case play, pause, toggle, next, previous, seek(Int) }

    var state: PlaybackState?
    var fetchedAt = Date()
    var devices: [SDevice] = []
    var showDevices = false
    var lastError: String?

    @ObservationIgnored private let api: SpotifyAPI
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var pending: ((String?) async throws -> Void)?
    @ObservationIgnored let engine = Engine.shared

    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(api: SpotifyAPI) {
        self.api = api
        NowPlaying.shared.configure(player: self)
        engine.onEvent = { [weak self] kind in
            Task { @MainActor in await self?.engineEvent(kind: kind) }
        }
    }

    var track: STrack? { state?.item }
    var isPlaying: Bool { state?.isPlaying ?? false }

    /// True when the active Spotify Connect device is the built-in engine on this iPhone.
    var isLocal: Bool { isLocalDevice(state?.device) }

    func progress(at date: Date) -> Int {
        guard let s = state else { return 0 }
        guard s.isPlaying else { return s.progressMs }
        let p = s.progressMs + Int(date.timeIntervalSince(fetchedAt) * 1000)
        return min(p, s.item?.durationMs ?? p)
    }

    // MARK: Polling / events

    func startPolling() {
        guard pollTask == nil, api.auth.isLoggedIn else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                var delay: Double = self.isLocal ? 15 : (self.isPlaying ? 3 : 10)
                if !self.isLocal, let s = self.state, s.isPlaying, let d = s.item?.durationMs {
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

    /// Called whenever the engine reports something (play, pause, next track, ...).
    /// Play/pause/position are applied instantly from the engine; the Web API is only asked
    /// (debounced) for metadata such as the new track.
    func engineEvent(kind: Int32) async {
        if kind == 0, state?.device == nil {
            if let id = engine.deviceID { try? await api.transfer(to: id, play: false) }
        }
        if isLocal, var s = state, [1, 2, 3, 5, 7].contains(kind) {
            s.isPlaying = engine.localPlaying
            s.progressMs = engine.localProgress()
            state = s
            fetchedAt = Date()
            NowPlaying.shared.update(state: state, fetchedAt: fetchedAt, local: true)
        }
        guard [0, 1, 4, 5, 6, 10].contains(kind) else { return } // only track changes need the API
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await self?.refresh()
            // Spotify's API sometimes still reports the previous track: check once more.
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    func refresh() async {
        do {
            var s = try await api.playbackState()
            if var st = s, isLocalDevice(st.device) {
                st.isPlaying = engine.localPlaying
                st.progressMs = engine.localProgress()
                s = st
            }
            state = s
            fetchedAt = Date()
        } catch {}
        NowPlaying.shared.update(state: state, fetchedAt: fetchedAt, local: isLocal)
    }

    private func isLocalDevice(_ d: SDevice?) -> Bool {
        guard let d else { return false }
        if let id = engine.deviceID, d.id == id { return true }
        return d.name == Engine.deviceName
    }

    func loadDevices() async {
        do { devices = try await api.devices() } catch { lastError = error.localizedDescription }
    }

    func openDevices() {
        showDevices = true
        Task { await loadDevices() }
    }

    // MARK: Commands

    /// Device to target when nothing is active: the built-in engine.
    private var fallbackDevice: String? {
        state?.device == nil && engine.isReady ? engine.deviceID : nil
    }

    private func perform(retryWith action: ((String?) async throws -> Void)? = nil, _ op: () async throws -> Void) async {
        do {
            try await op()
            try? await Task.sleep(for: .milliseconds(350))
            await refresh()
        } catch let e as APIError where e.isNoDevice {
            if let action, engine.isReady, let id = engine.deviceID {
                do { try await action(id); try? await Task.sleep(for: .milliseconds(350)); await refresh() }
                catch { lastError = error.localizedDescription }
            } else {
                pending = action
                openDevices()
            }
        } catch let e as APIError where e.message.localizedCaseInsensitiveContains("restriction") {
            // Spotify refuses commands that don't fit the current state (e.g. pause while loading): just resync.
            await refresh()
        } catch let e as APIError where e.status == 403 {
            lastError = "Spotify hat den Befehl abgelehnt: \(e.message)"
        } catch {
            lastError = error.localizedDescription
        }
    }

    func play(context: String? = nil, uris: [String]? = nil, offsetURI: String? = nil) async {
        let action: (String?) async throws -> Void = { [api] device in
            try await api.play(context: context, uris: uris, offsetURI: offsetURI, deviceID: device)
        }
        let target = fallbackDevice
        await perform(retryWith: action) { try await action(target) }
    }

    func playShuffled(context: String) async {
        try? await api.shuffle(true)
        await play(context: context)
    }

    func togglePlay() async {
        guard var s = state else {
            openDevices()
            return
        }
        let wasPlaying = s.isPlaying
        s.progressMs = progress(at: Date())
        s.isPlaying.toggle()
        state = s
        fetchedAt = Date()
        if isLocal { engine.playPause(); return }
        await perform(retryWith: wasPlaying ? nil : { [api] d in try await api.resume(deviceID: d) }) {
            if wasPlaying { try await api.pause() } else { try await api.resume() }
        }
    }

    func next() async {
        if isLocal { engine.next(); return }
        await perform { try await api.next() }
    }

    func previous() async {
        if isLocal { engine.previous(); return }
        if progress(at: Date()) > 4000 { await seek(0) } else { await perform { try await api.previous() } }
    }

    func seek(_ ms: Int) async {
        if var s = state { s.progressMs = ms; state = s; fetchedAt = Date() }
        if isLocal { engine.seek(ms); return }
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

    func playHere() async {
        guard let id = engine.deviceID else { return }
        showDevices = false
        await perform { try await api.transfer(to: id, play: true) }
    }

    /// Lock screen / Control Center / headphone buttons.
    func remote(_ action: RemoteAction) async {
        switch action {
        case .play: if isLocal { engine.play() } else if !isPlaying { await togglePlay() }
        case .pause: if isLocal { engine.pause() } else if isPlaying { await togglePlay() }
        case .toggle: await togglePlay()
        case .next: await next()
        case .previous: await previous()
        case .seek(let ms): await seek(ms)
        }
    }

    func openSpotifyApp() {
        if let url = URL(string: "spotify:") { UIApplication.shared.open(url) }
    }
}
