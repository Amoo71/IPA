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

    init(_ d: Device) { id = d.id; name = d.name; icon = d.icon }
}

struct DeviceQuery: EntityQuery {
    func entities(for identifiers: [DeviceEntity.ID]) async throws -> [DeviceEntity] {
        let all = DeviceStore.shared.load()
        return identifiers.compactMap { id in all.first { $0.id == id }.map(DeviceEntity.init) }
    }
    func suggestedEntities() async throws -> [DeviceEntity] { DeviceStore.shared.load().map(DeviceEntity.init) }
    func defaultResult() async -> DeviceEntity? { DeviceStore.shared.load().first.map(DeviceEntity.init) }
}

/// Wakes a computer – runs right where it is triggered (widget, control, shortcut), no app launch.
struct WakeDeviceIntent: AppIntent {
    static var title: LocalizedStringResource = "Wake Computer"
    static var description = IntentDescription("Sends a Wake-on-LAN packet.")
    static var openAppWhenRun = false

    @Parameter(title: "Computer") var device: DeviceEntity

    init() {}
    init(_ d: DeviceEntity) { device = d }

    static var parameterSummary: some ParameterSummary { Summary("Wake \(\.$device)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let d = DeviceStore.shared.device(device.id) else {
            return .result(dialog: "This computer no longer exists in WakeLAN.")
        }
        try WakeOnLAN.wake(d)
        DeviceStore.shared.markWoken(d.id)
        return .result(dialog: "Wake signal sent to \(d.name).")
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
