import Foundation
import Observation
import UIKit

/// Playback state, driven entirely by the built-in engine's events.
/// No polling, no Web API round trips for play/pause/skip – everything is instant.
@MainActor
@Observable
final class PlayerStore {
    var track: NowTrack?
    var isPlaying = false
    var isLoading = false
    var shuffle = false
    var repeatMode = 0          // 0 off, 1 context, 2 track
    var isLiked: Bool?
    var toast: String?
    var userID: String?

    @ObservationIgnored private(set) var positionMs = 0
    @ObservationIgnored private(set) var positionAt = Date()
    /// Bumped when the position jumps (seek/new track) so progress views can resync.
    var positionEpoch = 0

    @ObservationIgnored let engine = Engine.shared
    @ObservationIgnored private let api: SpotifyAPI
    @ObservationIgnored private var pending: (() -> Bool)?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var retriedWithFreshToken = false

    init(api: SpotifyAPI) {
        self.api = api
        engine.onEvent = { [weak self] kind, value, json in self?.handle(kind: kind, value: value, json: json) }
        NowPlaying.shared.configure(player: self)
    }

    var likedSongsContext: String? { userID.map { "spotify:user:\($0):collection" } }

    func progress(at date: Date) -> Int {
        guard isPlaying else { return positionMs }
        let p = positionMs + Int(date.timeIntervalSince(positionAt) * 1000)
        return min(p, track?.durationMs ?? p)
    }

    // MARK: Engine bootstrap

    /// Starts the engine; if it has no stored credentials yet, uses the login token once.
    func bootstrap() async {
        if engine.isConnecting {
            // already on its way
        } else if engine.hasCredentials {
            engine.ensureRunning()
        } else if let token = try? await api.auth.engineToken() {
            engine.start(token: token)
        }
        if userID == nil { userID = try? await api.me().id }
    }

    // MARK: Events

    private func setPosition(_ ms: UInt32) {
        positionMs = Int(ms)
        positionAt = Date()
        positionEpoch &+= 1
    }

    private func handle(kind: Int32, value: UInt32, json: String?) {
        switch kind {
        case 0:
            retriedWithFreshToken = false
            if let name = engine.username, !name.isEmpty { userID = name }
            if let action = pending {
                pending = nil
                if !action() { showToast("Abspielen fehlgeschlagen") }
            }
        case 1:
            isPlaying = true
            isLoading = false
            setPosition(value)
        case 2:
            isPlaying = false
            isLoading = false
            setPosition(value)
        case 3:
            isPlaying = false
            isLoading = false
        case 5:
            isLoading = true
            setPosition(value)
        case 6:
            showToast("Song nicht verfügbar – übersprungen")
        case 7:
            setPosition(value)
        case 9:
            isLoading = false
            // Stored credentials rejected? Try once with a fresh login token.
            if case .error(let msg) = engine.status, !retriedWithFreshToken,
               msg.localizedCaseInsensitiveContains("credential") || msg.localizedCaseInsensitiveContains("auth") {
                retriedWithFreshToken = true
                Task { if let t = try? await api.auth.engineToken() { engine.start(token: t) } }
            }
        case 10:
            // Connection dropped (e.g. after the app was suspended): reconnect quietly.
            Task {
                try? await Task.sleep(for: .seconds(1))
                if UIApplication.shared.applicationState == .active { engine.ensureRunning() }
            }
        case 13:
            if let t = json.flatMap(NowTrack.init(json:)) {
                let changed = t.uri != track?.uri
                track = t
                if changed {
                    isLiked = nil
                    Task { await refreshLiked() }
                }
            }
        case 14:
            shuffle = value == 1
        case 15:
            repeatMode = Int(value)
        default:
            break
        }
        NowPlaying.shared.update(player: self)
    }

    // MARK: Commands

    /// Runs a command now, or as soon as the engine is connected.
    private func run(_ action: @escaping () -> Bool) {
        if engine.isReady {
            if !action() { showToast("Befehl fehlgeschlagen") }
        } else {
            pending = action
            showToast("Verbinde mit Spotify …")
            Task { await bootstrap() }
        }
    }

    func play(context: String? = nil, uris: [String]? = nil, offsetURI: String? = nil) {
        let shuffle = self.shuffle
        isLoading = true
        run { [engine] in
            if let context {
                return engine.load(context: context, track: offsetURI, shuffle: shuffle)
            }
            if let uris, !uris.isEmpty {
                let index = offsetURI.flatMap { uris.firstIndex(of: $0) } ?? 0
                return engine.load(tracks: uris, index: index, shuffle: shuffle)
            }
            return false
        }
    }

    func playShuffled(context: String) {
        shuffle = true
        isLoading = true
        run { [engine] in engine.load(context: context, track: nil, shuffle: true) }
    }

    func togglePlay() {
        guard track != nil else { return }
        positionMs = progress(at: Date())
        positionAt = Date()
        isPlaying.toggle()
        engine.playPause()
        NowPlaying.shared.update(player: self)
    }

    func resume() { if !isPlaying { togglePlay() } }
    func pause() { if isPlaying { togglePlay() } }

    func next() { engine.next() }

    func previous() { engine.previous() }

    func seek(_ ms: Int) {
        setPosition(UInt32(max(ms, 0)))
        engine.seek(ms)
        NowPlaying.shared.update(player: self)
    }

    func toggleShuffle() {
        shuffle.toggle()
        engine.setShuffle(shuffle)
    }

    func cycleRepeat() {
        repeatMode = (repeatMode + 1) % 3
        engine.setRepeat(repeatMode)
    }

    func addToQueue(_ uri: String) {
        run { [engine] in engine.addToQueue(uri) }
        showToast("Zur Warteschlange hinzugefügt")
    }

    // MARK: Likes

    func refreshLiked() async {
        guard let id = track?.trackID else { return }
        isLiked = (try? await api.isSaved(trackID: id))
    }

    func toggleLike() {
        guard let id = track?.trackID else { return }
        let newValue = !(isLiked ?? false)
        isLiked = newValue
        Task {
            do { try await api.setSaved(trackID: id, newValue) } catch {
                isLiked = !newValue
                showToast("Konnte Lieblingssongs nicht ändern")
            }
        }
        showToast(newValue ? "Zu Lieblingssongs hinzugefügt" : "Aus Lieblingssongs entfernt")
    }

    // MARK: Toast

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { toast = nil }
        }
    }
}
