import Foundation
import Network
import Observation

/// One monitor for the whole app: online or not, and on mobile data or not.
@MainActor
@Observable
final class Net {
    static let shared = Net()

    private(set) var online = true
    private(set) var constrained = false
    private(set) var expensive = false
    /// Goes up each time the connection comes back (views use it to retry).
    private(set) var generation = 0
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let on = path.status != .unsatisfied, low = path.isConstrained, exp = path.isExpensive
            Task { @MainActor in Net.shared.apply(on, low, exp) }
        }
        monitor.start(queue: DispatchQueue(label: "net", qos: .utility))
    }

    private func apply(_ on: Bool, _ low: Bool, _ exp: Bool) {
        if low != constrained { constrained = low }
        if exp != expensive { expensive = exp; Torrents.shared.networkChanged() }
        guard on != online else { return }
        online = on
        guard on else { return }
        // flapping connection (lift, Wi-Fi ↔ mobile): only once it holds
        settle?.cancel()
        settle = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, self.online else { return }
            self.generation += 1
            Browser.shared.networkBack()
            Downloads.shared.networkBack()
        }
    }
}
