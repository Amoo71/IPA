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
            case .systemSmall: small(entry.devices[0])
            case .systemMedium:
                HStack(spacing: 10) { ForEach(entry.devices) { tile($0) } }
            default:
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow { cell(0); cell(1) }
                    GridRow { cell(2); cell(3) }
                }
            }
        }
    }

    @ViewBuilder private func cell(_ i: Int) -> some View {
        if entry.devices.indices.contains(i) { tile(entry.devices[i]) } else { Color.clear }
    }

    private func color(_ d: Device) -> Color { Color(hex: Palette.hex[d.tint % Palette.hex.count]) }

    private func sent(_ d: Device) -> String? {
        if entry.errors[d.id] != nil { return "Failed – open app" }
        guard let t = entry.wakes[d.id], Date().timeIntervalSince(t) < 6 * 3600 else { return nil }
        return "Sent " + t.formatted(date: .omitted, time: .shortened)
    }

    private func small(_ d: Device) -> some View {
        Button(intent: WakeDeviceIntent(DeviceEntity(d))) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image(systemName: d.icon).font(.title3.weight(.semibold)).foregroundStyle(color(d))
                    Spacer()
                }
                Spacer(minLength: 4)
                PowerOrb(color: color(d), size: 54)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 4)
                Text(d.name).font(.headline).lineLimit(1)
                Text(sent(d) ?? "Tap to wake").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private func tile(_ d: Device) -> some View {
        Button(intent: WakeDeviceIntent(DeviceEntity(d))) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Image(systemName: d.icon).font(.title3.weight(.semibold)).foregroundStyle(color(d))
                    Spacer()
                    PowerOrb(color: color(d), size: 34)
                }
                Spacer(minLength: 0)
                Text(d.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(sent(d) ?? "Tap to wake").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.6))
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

/// Glassy power button.
struct PowerOrb: View {
    let color: Color
    let size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(color.gradient.opacity(0.9))
            Circle().fill(LinearGradient(colors: [.white.opacity(0.45), .clear], startPoint: .top, endPoint: .center)).padding(2)
            Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.8)
            Image(systemName: "power").font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: color.opacity(0.45), radius: 8, y: 3)
        .widgetAccentable()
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
