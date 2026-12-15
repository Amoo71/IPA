import SwiftUI

struct DeviceEditor: View {
    let device: Device?
    let onSave: (Device) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var mac = ""
    @State private var address = ""
    @State private var portChoice = 9          // 9, 7 or 0 = custom
    @State private var customPort = ""
    @State private var icon = "desktopcomputer"
    @State private var tint = 0

    private var macValid: Bool { Device.parseMAC(mac) != nil }
    private var port: Int { portChoice == 0 ? (Int(customPort) ?? 0) : portChoice }
    private var valid: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && macValid && (1...65535).contains(port) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("MAC address (AA:BB:CC:DD:EE:FF)", text: $mac)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                } footer: {
                    if !mac.isEmpty && !macValid { Text("Needs 12 hex digits, e.g. 3C:7C:3F:12:AB:9E").foregroundStyle(.red) }
                }

                Section {
                    TextField("IP or hostname (optional)", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("Port", selection: $portChoice) {
                        Text("9").tag(9)
                        Text("7").tag(7)
                        Text("Custom").tag(0)
                    }
                    .pickerStyle(.segmented)
                    if portChoice == 0 {
                        TextField("Port (1–65535)", text: $customPort).keyboardType(.numberPad)
                    }
                } header: {
                    Text("Network")
                } footer: {
                    Text("Leave the address empty to broadcast on your Wi-Fi. Enter the PC's IP for a direct packet, or your public IP / DynDNS name with port forwarding to wake it over the internet.")
                }

                Section("Look") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
                        ForEach(Device.icons, id: \.self) { i in
                            Image(systemName: i)
                                .font(.title3)
                                .frame(width: 44, height: 44)
                                .background(icon == i ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 12))
                                .onTapGesture { icon = i }
                        }
                    }
                    HStack {
                        ForEach(Palette.hex.indices, id: \.self) { i in
                            Circle().fill(Color(hex: Palette.hex[i]))
                                .frame(width: 30, height: 30)
                                .overlay(Circle().stroke(.white, lineWidth: tint == i ? 2.5 : 0))
                                .onTapGesture { tint = i }
                            if i < Palette.hex.count - 1 { Spacer(minLength: 0) }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle(device == nil ? "Add Computer" : "Edit Computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var d = device ?? Device(name: "", mac: "", address: "")
                        d.name = name.trimmingCharacters(in: .whitespaces)
                        d.mac = Device.format(Device.parseMAC(mac) ?? [])
                        d.address = address.trimmingCharacters(in: .whitespaces)
                        d.port = port
                        d.icon = icon
                        d.tint = tint
                        onSave(d)
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
            .onAppear {
                guard let d = device else { return }
                name = d.name; mac = d.mac; address = d.address; icon = d.icon; tint = d.tint
                if d.port == 9 || d.port == 7 { portChoice = d.port } else { portChoice = 0; customPort = "\(d.port)" }
            }
        }
    }
}

/// How to put one computer on the Home Screen, Lock Screen, Control Center or Action button.
struct AddToHomeHelp: View {
    let device: Device
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section("Home Screen widget") {
                    step("1", "Touch and hold the Home Screen → Edit → Add Widget → WakeLAN.")
                    step("2", "Pick Small (1 computer), Medium (2) or Large (4).")
                    step("3", "Touch and hold the widget → Edit Widget → choose \(device.name).")
                }
                Section("Lock Screen, Control Center, Action button") {
                    step("1", "Lock Screen: Customize → widgets → WakeLAN.")
                    step("2", "Control Center: Edit → Add a Control → Wake Computer → \(device.name). The same control works on the Action button.")
                }
                Section("Home Screen icon (Shortcut)") {
                    step("1", "Open Shortcuts → + → add “Wake Computer” (WakeLAN) → choose \(device.name).")
                    step("2", "Share → Add to Home Screen. Or say “Wake \(device.name) with WakeLAN”.")
                    Button {
                        UIPasteboard.general.string = "wakelan://wake/\(device.id)"
                        copied = true
                    } label: {
                        Label(copied ? "Link copied" : "Copy wake link (for “Open URL”)", systemImage: copied ? "checkmark" : "link")
                    }
                }
            }
            .navigationTitle(device.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(n).font(.caption.weight(.bold)).frame(width: 22, height: 22).background(.tint.opacity(0.25), in: Circle())
            Text(text).font(.subheadline)
        }
    }
}
