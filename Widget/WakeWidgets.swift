import WidgetKit
import SwiftUI
import AppIntents

@main
struct WakeWidgets: WidgetBundle {
    var body: some Widget {
        WakeWidget()
        if #available(iOS 18.0, *) { WakeControl() }
    }
}

// MARK: - Home & Lock Screen widget

struct WakeEntry: TimelineEntry {
    let date: Date
    let devices: [Device]
    let wakes: [String: Date]
    var errors: [String: String] = [:]
}

struct WakeProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WakeEntry {
        WakeEntry(date: .now, devices: [Device(name: "Gaming PC", mac: "00:11:22:33:44:55", address: "")], wakes: [:])
    }

    func snapshot(for configuration: WidgetDevicesIntent, in context: Context) async -> WakeEntry { entry(configuration, context) }

    func timeline(for configuration: WidgetDevicesIntent, in context: Context) async -> Timeline<WakeEntry> {
        // static content: only reloads when devices change or a wake is sent (no battery use)
        Timeline(entries: [entry(configuration, context)], policy: .never)
    }

    private func entry(_ c: WidgetDevicesIntent, _ ctx: Context) -> WakeEntry {
        let all = DeviceStore.shared.load()
        let count: Int
        switch ctx.family {
        case .systemMedium: count = 2
        case .systemLarge, .systemExtraLarge: count = 4
        default: count = 1
        }
        var picked = (c.devices ?? []).compactMap { Device.resolve($0.id) }
        if picked.isEmpty { picked = Array(all.prefix(count)) }
        let list = Array(picked.prefix(count))
        var wakes: [String: Date] = [:]
        var errors: [String: String] = [:]
        for d in list {
            wakes[d.id] = DeviceStore.shared.lastWake(d.id)
            errors[d.id] = DeviceStore.shared.lastError(d.id)
        }
        return WakeEntry(date: .now, devices: list, wakes: wakes, errors: errors)
    }
}

struct WakeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "WakeWidget", intent: WidgetDevicesIntent.self, provider: WakeProvider()) { entry in
            WakeWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(white: 0.13), Color(white: 0.05)], startPoint: .top, endPoint: .bottom)
                }
        }
        .configurationDisplayName("Wake Computers")
        .description("Tap to wake a computer. Small: 1, medium: 2, large: 4.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct WakeWidgetView: View {
    let entry: WakeEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.devices.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "power").font(.title2.weight(.bold))
                Text("Hold → Edit Widget → choose a computer").font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            .widgetURL(URL(string: "wakelan://add"))
        } else {
            switch family {
            case .accessoryCircular: circular(entry.devices[0])
            case .accessoryRectangular: rectangular(entry.devices[0])
            case .accessoryInline: inline(entry.devices[0])
            case .systemSmall: cell(entry.devices[0], orb: 74)
            case .systemMedium:
                HStack(spacing: 0) { ForEach(entry.devices) { cell($0, orb: 64).frame(maxWidth: .infinity) } }
            default:
                Grid(horizontalSpacing: 0, verticalSpacing: 18) {
                    GridRow { slot(0); slot(1) }
                    GridRow { slot(2); slot(3) }
                }
            }
        }
    }

    @ViewBuilder private func slot(_ i: Int) -> some View {
        if entry.devices.indices.contains(i) { cell(entry.devices[i], orb: 70).frame(maxWidth: .infinity) } else { Color.clear }
    }

    private func color(_ d: Device) -> Color { Color(hex: Palette.hex[d.tint % Palette.hex.count]) }

    private func sent(_ d: Device) -> String? {
        if entry.errors[d.id] != nil { return "Failed – open app" }
        guard let t = entry.wakes[d.id], Date().timeIntervalSince(t) < 6 * 3600 else { return nil }
        return "Sent " + t.formatted(date: .omitted, time: .shortened)
    }

    /// Just the glass button, with icon + name underneath.
    private func cell(_ d: Device, orb: CGFloat) -> some View {
        let failed = entry.errors[d.id] != nil
        return Button(intent: WakeDeviceIntent(DeviceEntity(d))) {
            VStack(spacing: 8) {
                GlassPowerButton(color: color(d), size: orb)
                HStack(spacing: 5) {
                    Image(systemName: failed ? "exclamationmark.triangle.fill" : d.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(failed ? .red : color(d))
                    Text(d.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func circular(_ d: Device) -> some View {
        Button(intent: WakeDeviceIntent(DeviceEntity(d))) {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: "power").font(.system(size: 18, weight: .bold))
                    Text(d.name).font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(4)
            }
        }
        .buttonStyle(.plain)
        .widgetAccentable()
    }

    private func rectangular(_ d: Device) -> some View {
        Button(intent: WakeDeviceIntent(DeviceEntity(d))) {
            HStack(spacing: 8) {
                Image(systemName: "power.circle.fill").font(.title)
                VStack(alignment: .leading) {
                    Text(d.name).font(.headline).lineLimit(1)
                    Text(sent(d) ?? "Tap to wake").font(.caption).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
        .widgetAccentable()
    }

    private func inline(_ d: Device) -> some View {
        Label("Wake \(d.name)", systemImage: "power")
    }
}

/// Liquid Glass power button: real glass on iOS 26+, a hand-made glass look before.
struct GlassPowerButton: View {
    let color: Color
    let size: CGFloat

    var body: some View {
        let symbol = Image(systemName: "power")
            .font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .widgetAccentable()
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            symbol.glassEffect(.regular.tint(color.opacity(0.25)), in: Circle())
        } else {
            symbol.background(fallback)
        }
        #else
        symbol.background(fallback)
        #endif
    }

    private var fallback: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [.white.opacity(0.16), color.opacity(0.12), .white.opacity(0.05)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center)).padding(1.5)
            Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.08), .white.opacity(0.3)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
    }
}

// MARK: - Control Center / Lock Screen / Action button (iOS 18+)

@available(iOS 18.0, *)
struct WakeControlConfig: ControlConfigurationIntent {
    static var title: LocalizedStringResource = "Wake Computer"
    @Parameter(title: "Computer") var device: DeviceEntity?
}

@available(iOS 18.0, *)
struct WakeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "WakeControl", intent: WakeControlConfig.self) { config in
            ControlWidgetButton(action: WakeDeviceIntent(config.device ?? DeviceEntity(Device(id: "none", name: "Computer", mac: "", address: "")))) {
                Label(config.device?.name ?? "Wake", systemImage: "power")
            }
        }
        .displayName("Wake Computer")
        .description("Wakes the chosen computer.")
        .promptsForUserConfiguration()
    }
}
