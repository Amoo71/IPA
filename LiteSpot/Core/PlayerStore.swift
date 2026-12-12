import Foundation
import Observation
import UIKit

/// Playback state.
/// - `.engine` (default): the built-in engine plays; state comes from its events, no polling.
/// - `.remote`: fallback when Spotify refuses the engine's decryption keys for this account –
///   LiteSpot stays the UI and remote-controls the official Spotify app (Spotify Connect).
@MainActor
@Observable
final class PlayerStore {
    enum Mode: String { case engine, remote }

    var track: NowTrack?
    var isPlaying = false
    var isLoading = false
    var shuffle = false
    var repeatMode = 0          // 0 off, 1 context, 2 track
    var isLiked: Bool?
    var toast: String?
    var userID: String?
    var mode: Mode = Mode(rawValue: UserDefaults.standard.string(forKey: "playback.mode") ?? "") ?? .engine
    var remoteDevice: String?
    /// Spotify refused the engine's audio keys → offer the remote mode.
    var showKeyRefusal = false

    @ObservationIgnored private(set) var positionMs = 0
    @ObservationIgnored private(set) var positionAt = Date()
    /// Bumped when the position jumps (seek/new track) so progress views can resync.
    var positionEpoch = 0

    @ObservationIgnored let engine = Engine.shared
    @ObservationIgnored private let api: SpotifyAPI
    @ObservationIgnored private var pending: (() -> Bool)?
    @ObservationIgnored private var pendingRemote: (() async -> Void)?
    @ObservationIgnored private var lastPlayRequest: (context: String?, uris: [String]?, offset: String?)?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var retriedWithFreshToken = false

    init(api: SpotifyAPI) {
        self.api = api
        engine.onEvent = { [weak self] kind, value, json in self?.handle(kind: kind, value: value, json: json) }
        NowPlaying.shared.configure(player: self)
    }

    var likedSongsContext: String? { userID.map { "spotify:user:\($0):collection" } }
    var isRemote: Bool { mode == .remote }

    func progress(at date: Date) -> Int {
        guard isPlaying else { return positionMs }
        let p = positionMs + Int(date.timeIntervalSince(positionAt) * 1000)
        return min(p, track?.durationMs ?? p)
    }

    private func setPosition(_ ms: Int) {
        positionMs = ms
        positionAt = Date()
        positionEpoch &+= 1
    }

    // MARK: Lifecycle

    /// Called when the app becomes active.
    func bootstrap() async {
        if userID == nil { userID = try? await api.me().id }
        switch mode {
        case .engine:
            if engine.isConnecting {
                // already on its way
            } else if engine.hasCredentials {
                engine.ensureRunning()
            } else if let token = try? await api.auth.engineToken() {
                engine.start(token: token)
            }
        case .remote:
            startPolling()
            if let action = pendingRemote {
                pendingRemote = nil
                try? await Task.sleep(for: .seconds(1.2)) // give the Spotify app a moment to register
                await action()
            }
        }
    }

    func appWillResignActive() { stopPolling() }

    func setMode(_ m: Mode) {
        guard m != mode else { return }
        mode = m
        UserDefaults.standard.set(m.rawValue, forKey: "playback.mode")
        track = nil
        isPlaying = false
        isLoading = false
        switch m {
        case .remote:
            engine.stop()
            NowPlaying.shared.clear()
            startPolling()
        case .engine:
            stopPolling()
            engine.start(token: nil)
        }
    }

    // MARK: Engine events

    private func handle(kind: Int32, value: UInt32, json: String?) {
        guard mode == .engine else { return }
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
            setPosition(Int(value))
        case 2:
            isPlaying = false
            isLoading = false
            setPosition(Int(value))
        case 3:
            isPlaying = false
            isLoading = false
        case 5:
            isLoading = true
            setPosition(Int(value))
        case 6:
            showToast("Song nicht verfügbar – übersprungen")
        case 7:
            setPosition(Int(value))
        case 9:
            isLoading = false
            if case .error(let msg) = engine.status, !retriedWithFreshToken,
               msg.localizedCaseInsensitiveContains("credential") || msg.localizedCaseInsensitiveContains("auth") {
                retriedWithFreshToken = true
                Task { if let t = try? await api.auth.engineToken() { engine.start(token: t) } }
            }
        case 10:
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
        case 16:
            isLoading = false
            isPlaying = false
            showKeyRefusal = true
        default:
            break
        }
        NowPlaying.shared.update(player: self)
    }

    // MARK: Remote mode (official Spotify app)

    private func startPolling() {
        guard mode == .remote, pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshRemote()
                // Ask again only when something is due to change (song end), at most every 30 s.
                var delay = 30.0
                if self.isPlaying, let d = self.track?.durationMs {
                    let left = Double(d - self.progress(at: Date())) / 1000
                    if left > 0 { delay = min(30, left + 1.5) }
                }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func refreshRemote() async {
        guard let s = try? await api.playbackState() else { return }
        isPlaying = s.isPlaying
        isLoading = false
        shuffle = s.shuffleState
        repeatMode = s.repeatState == "track" ? 2 : (s.repeatState == "context" ? 1 : 0)
        remoteDevice = s.device?.name
        setPosition(s.progressMs)
        if let item = s.item {
            let t = NowTrack(track: item)
            if t.uri != track?.uri {
                track = t
                isLiked = nil
                Task { await refreshLiked() }
            }
        }
    }

    /// Runs a Web API player command; finds/opens the Spotify app when no device is active.
    private func remote(_ op: @escaping (String?) async throws -> Void) {
        Task {
            do {
                try await op(nil)
            } catch let e as APIError where e.isNoDevice {
                if let device = await pickDevice() {
                    do { try await op(device) } catch { showToast(error.localizedDescription) }
                } else {
                    pendingRemote = { [weak self] in
                        guard let self else { return }
                        if let device = await self.pickDevice() {
                            do { try await op(device) } catch { self.showToast(error.localizedDescription) }
                        } else {
                            self.showToast("Spotify-App nicht gefunden – öffne sie einmal kurz.")
                        }
                    }
                    showToast("Spotify-App wird geöffnet – komm danach zurück")
                    if let url = URL(string: "spotify:") { _ = await UIApplication.shared.open(url) }
                    return
                }
            } catch let e as APIError where e.status == 401 || e.status == 403 {
                showToast(e.message.localizedCaseInsensitiveContains("premium")
                          ? "Für die Steuerung braucht Spotify Premium."
                          : "Bitte in den Einstellungen die Client ID neu verbinden.")
                return
            } catch {
                showToast(error.localizedDescription)
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
            await refreshRemote()
        }
    }

    private func pickDevice() async -> String? {
        let devices = (try? await api.devices()) ?? []
        let candidates = devices.filter { $0.name != Engine.deviceName && $0.id != engine.deviceID }
        return (candidates.first(where: { $0.isActive })
            ?? candidates.first(where: { $0.type.lowercased() == "smartphone" })
            ?? candidates.first)?.id
    }

    // MARK: Commands

    /// Runs an engine command now, or as soon as the engine is connected.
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
        lastPlayRequest = (context, uris, offsetURI)
        isLoading = true
        if mode == .remote {
            remote { [api] device in
                try await api.remotePlay(context: context, uris: uris, offsetURI: offsetURI, deviceID: device)
            }
            return
        }
        let shuffle = self.shuffle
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
        lastPlayRequest = (context, nil, nil)
        if mode == .remote {
            remote { [api] device in
                try? await api.remoteShuffle(true)
                try await api.remotePlay(context: context, uris: nil, offsetURI: nil, deviceID: device)
            }
            return
        }
        isLoading = true
        run { [engine] in engine.load(context: context, track: nil, shuffle: true) }
    }

    /// After switching to the remote mode: play what the user tapped last.
    func switchToRemoteAndRetry() {
        showKeyRefusal = false
        setMode(.remote)
        if let r = lastPlayRequest {
            play(context: r.context, uris: r.uris, offsetURI: r.offset)
        }
    }

    func togglePlay() {
        guard track != nil else { return }
        positionMs = progress(at: Date())
        positionAt = Date()
        let wasPlaying = isPlaying
        isPlaying.toggle()
        if mode == .remote {
            remote { [api] _ in if wasPlaying { try await api.remotePause() } else { try await api.remoteResume() } }
        } else {
            engine.playPause()
            NowPlaying.shared.update(player: self)
        }
    }

    func resume() { if !isPlaying { togglePlay() } }
    func pause() { if isPlaying { togglePlay() } }

    func next() {
        if mode == .remote { remote { [api] _ in try await api.remoteNext() } } else { engine.next() }
    }

    func previous() {
        if mode == .remote { remote { [api] _ in try await api.remotePrevious() } } else { engine.previous() }
    }

    func seek(_ ms: Int) {
        setPosition(max(ms, 0))
        if mode == .remote {
            remote { [api] _ in try await api.remoteSeek(ms) }
        } else {
            engine.seek(ms)
            NowPlaying.shared.update(player: self)
        }
    }

    func toggleShuffle() {
        shuffle.toggle()
        let on = shuffle
        if mode == .remote { remote { [api] _ in try await api.remoteShuffle(on) } } else { engine.setShuffle(on) }
    }

    func cycleRepeat() {
        repeatMode = (repeatMode + 1) % 3
        let m = repeatMode
        if mode == .remote { remote { [api] _ in try await api.remoteRepeat(m) } } else { engine.setRepeat(m) }
    }

    func addToQueue(_ uri: String) {
        if mode == .remote {
            remote { [api] _ in try await api.send("POST", "me/player/queue", ["uri": uri]) }
        } else {
            run { [engine] in engine.addToQueue(uri) }
        }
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
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled { toast = nil }
        }
    }
}
