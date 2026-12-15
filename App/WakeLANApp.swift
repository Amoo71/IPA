import SwiftUI
import AppIntents

@main
struct WakeLANApp: App {
    @State private var model = Model()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Color(hex: "#6E8BFF"))
                .onOpenURL { model.handle($0) }
        }
    }
}

@Observable
final class Model {
    var devices: [Device] = DeviceStore.shared.load()
    var status: [String: String] = [:]          // device id → short message
    var addRequested = false

    func save() {
        DeviceStore.shared.save(devices)
        WakeShortcuts.updateAppShortcutParameters()
    }

    func upsert(_ d: Device) {
        if let i = devices.firstIndex(where: { $0.id == d.id }) { devices[i] = d } else { devices.append(d) }
        save()
    }

    func delete(_ d: Device) { devices.removeAll { $0.id == d.id }; save() }

    func wake(_ d: Device) {
        do {
            try WakeOnLAN.wake(d)
            DeviceStore.shared.markWoken(d.id)
            status[d.id] = "Sent " + Date().formatted(date: .omitted, time: .shortened)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            status[d.id] = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    /// wakelan://wake/<id> (home screen bookmark / Shortcuts "Open URL"), wakelan://add
    func handle(_ url: URL) {
        if url.host == "add" { addRequested = true; return }
        if url.host == "wake", let id = url.pathComponents.dropFirst().first, let d = devices.first(where: { $0.id == id }) { wake(d) }
    }
}

/// "Wake <computer> with WakeLAN" – appears in Shortcuts and Siri automatically.
struct WakeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WakeDeviceIntent(),
                    phrases: ["Wake \(\.$device) with \(.applicationName)", "Turn on \(\.$device) with \(.applicationName)"],
                    shortTitle: "Wake Computer",
                    systemImageName: "power")
    }
    static var shortcutTileColor: ShortcutTileColor = .navy
}
