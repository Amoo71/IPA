import AppIntents
import WidgetKit

/// A device as seen by Shortcuts, widgets and controls.
struct DeviceEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Computer"
    static var defaultQuery = DeviceQuery()

    var id: String
    var name: String
    var icon: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: icon))
    }

    init(_ d: Device) { id = d.token; name = d.name; icon = d.icon }
}

struct DeviceQuery: EntityQuery {
    func entities(for identifiers: [DeviceEntity.ID]) async throws -> [DeviceEntity] {
        identifiers.compactMap { Device.resolve($0).map(DeviceEntity.init) }
    }
    func suggestedEntities() async throws -> [DeviceEntity] { DeviceStore.shared.load().map(DeviceEntity.init) }
    func defaultResult() async -> DeviceEntity? { DeviceStore.shared.load().first.map(DeviceEntity.init) }
}

/// Wakes a computer. As a LiveActivityIntent iOS runs it in the APP's process (started invisibly
/// in the background) even when tapped in a widget – the widget extension itself isn't allowed to
/// send into the local network, the app is.
struct WakeDeviceIntent: AppIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Wake Computer"
    static var description = IntentDescription("Sends a Wake-on-LAN packet.")
    static var openAppWhenRun = false

    @Parameter(title: "Computer") var device: DeviceEntity

    init() {}
    init(_ d: DeviceEntity) { device = d }

    static var parameterSummary: some ParameterSummary { Summary("Wake \(\.$device)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let d = Device.resolve(device.id) else {
            return .result(dialog: "This computer no longer exists in WakeLAN.")
        }
        do {
            try WakeOnLAN.wake(d)
            DeviceStore.shared.markResult(d.id, error: nil)
            return .result(dialog: "Wake signal sent to \(d.name).")
        } catch {
            DeviceStore.shared.markResult(d.id, error: error.localizedDescription)
            return .result(dialog: "\(error.localizedDescription)")
        }
    }
}

/// Which computers a widget shows (small 1, medium 2, large 4).
struct WidgetDevicesIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Computers"
    static var description = IntentDescription("Choose the computers to show.")

    @Parameter(title: "Computers", size: [.systemSmall: 1, .systemMedium: 2, .systemLarge: 4,
                                         .accessoryCircular: 1, .accessoryRectangular: 1, .accessoryInline: 1])
    var devices: [DeviceEntity]?
}
