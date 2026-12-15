import SwiftUI

struct ContentView: View {
    @Environment(Model.self) private var model
    @State private var editing: Device?
    @State private var adding = false
    @State private var helpFor: Device?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    if model.devices.isEmpty { empty }
                    ForEach(model.devices) { d in
                        DeviceCard(device: d, status: model.status[d.id],
                                   wake: { model.wake(d) },
                                   edit: { editing = d },
                                   help: { helpFor = d },
                                   delete: { model.delete(d) })
                    }
                }
                .padding(16)
            }
            .background(background.ignoresSafeArea())
            .navigationTitle("WakeLAN")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add computer")
                }
            }
            .sheet(isPresented: $adding) { DeviceEditor(device: nil) { model.upsert($0) } }
            .sheet(item: $editing) { d in DeviceEditor(device: d) { model.upsert($0) } }
            .sheet(item: $helpFor) { d in AddToHomeHelp(device: d) }
            .onChange(of: model.addRequested) { _, on in if on { adding = true; model.addRequested = false } }
        }
    }

    private var background: some View {
        ZStack {
            Color.black
            RadialGradient(colors: [Color(hex: "#2A3A8F").opacity(0.55), .clear], center: .topLeading, startRadius: 10, endRadius: 520)
            RadialGradient(colors: [Color(hex: "#0E6B57").opacity(0.35), .clear], center: .bottomTrailing, startRadius: 10, endRadius: 480)
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "power.circle.fill").font(.system(size: 64)).foregroundStyle(.tint)
            Text("No computers yet").font(.title2.weight(.bold))
            Text("Add your PC with its MAC address. Make sure Wake-on-LAN is enabled in its BIOS/UEFI and network adapter settings.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { adding = true } label: {
                Label("Add computer", systemImage: "plus").font(.headline).padding(.horizontal, 22).padding(.vertical, 12)
            }
            .glassButton()
        }
        .padding(28)
        .glassCard()
        .padding(.top, 40)
    }
}

struct DeviceCard: View {
    let device: Device
    let status: String?
    let wake: () -> Void
    let edit: () -> Void
    let help: () -> Void
    let delete: () -> Void
    @State private var pressed = false

    private var color: Color { Color(hex: Palette.hex[device.tint % Palette.hex.count]) }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: device.icon)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 52, height: 52)
                .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name).font(.headline).lineLimit(1)
                Text(device.mac).font(.caption.monospaced()).foregroundStyle(.secondary)
                Text(status ?? (device.address.isEmpty ? "LAN broadcast · port \(device.port)" : "\(device.address) · port \(device.port)"))
                    .font(.caption).foregroundStyle(status?.hasPrefix("Sent") == true ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    .lineLimit(2)
            }
            Spacer(minLength: 6)
            Button(action: wake) {
                Image(systemName: "power")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
                    .background(color.gradient, in: Circle())
                    .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center)).padding(2))
                    .shadow(color: color.opacity(0.5), radius: 10, y: 4)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Wake \(device.name)")
        }
        .padding(14)
        .glassCard()
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .contextMenu {
            Button(action: wake) { Label("Wake", systemImage: "power") }
            Button(action: edit) { Label("Edit", systemImage: "pencil") }
            Button(action: help) { Label("Widget & Shortcut", systemImage: "square.grid.2x2") }
            Button {
                UIPasteboard.general.string = "wakelan://wake/\(device.id)"
            } label: { Label("Copy wake link", systemImage: "link") }
            Button(role: .destructive, action: delete) { Label("Delete", systemImage: "trash") }
        }
        .onTapGesture(perform: edit)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.5), value: configuration.isPressed)
    }
}

// MARK: - Liquid Glass (iOS 26+) with a frosted fallback

extension View {
    @ViewBuilder func glassCard() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        #else
        self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        #endif
    }

    @ViewBuilder func glassButton() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        }
        #else
        self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        #endif
    }
}
