import Foundation
import Network
import Observation

/// Is there a network right now? One monitor for the whole app: nothing starts requests that can only
/// run into a timeout, and everything that failed is picked up once the connection is back.
@MainActor
@Observable
final class Net {
    static let shared = Net()

    private(set) var online = true
    /// Low Data Mode: no automatic downloads.
    private(set) var constrained = false
    /// Goes up each time the connection comes back (views use it to retry).
    private(set) var generation = 0
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let on = path.status != .unsatisfied, low = path.isConstrained
            Task { @MainActor in Net.shared.apply(on, low) }
        }
        monitor.start(queue: DispatchQueue(label: "net", qos: .utility))
    }

    private func apply(_ on: Bool, _ low: Bool) {
        if low != constrained { constrained = low }
        guard on != online else { return }
        online = on
        guard on else { return }
        // flapping connection (lift, Wi-Fi ↔ mobile): only once it holds
        settle?.cancel()
        settle = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, self.online else { return }
            self.generation += 1
            WebPlayer.shared.networkBack()
            if SpotifyAccount.shared.canLoad { LibraryStore.shared.kick() }
        }
    }
}
