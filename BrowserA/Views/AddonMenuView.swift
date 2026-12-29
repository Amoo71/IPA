import SwiftUI
import WebKit
import UIKit

/// The add-on's own menu: a Chrome extension's popup/options page, a userscript's
/// menu commands, or a userstyle's settings (variables).
struct AddonMenuView: View {
    let addon: Addon
    @Environment(\.dismiss) private var dismiss
    @State private var page: String?
    @State private var commands: [String?] = []
    @State private var loaded = false
    @State private var vars: [StyleVar] = []
    @State private var ran: String?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(addon.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } }
                    if addon.kind == .extensionPack || addon.isUserScript == true {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { Browser.shared.current.reload() } label: { Image(systemName: "arrow.clockwise") }
                                .accessibilityLabel(L("Reload page", "Seite neu laden"))
                        }
                    }
                }
        }
        .tint(Color.brand)
        .onAppear {
            vars = addon.vars ?? []
            page = addon.popup ?? addon.options
        }
    }

    @ViewBuilder
    private var content: some View {
        if addon.kind == .extensionPack, let p = page {
            VStack(spacing: 0) {
                if addon.popup != nil, addon.options != nil {
                    Picker("", selection: Binding(get: { page ?? "" }, set: { page = $0 })) {
                        Text(L("Menu", "Menü")).tag(addon.popup ?? "")
                        Text(L("Options", "Optionen")).tag(addon.options ?? "")
                    }
                    .pickerStyle(.segmented)
                    .padding(12)
                }
                ExtensionPageView(addon: addon, path: p, onClose: { dismiss() }, onNavigate: { page = $0 })
                    .ignoresSafeArea(edges: .bottom)
            }
        } else if addon.isUserScript == true {
            commandsList
        } else if !vars.isEmpty {
            StyleVarsEditor(addon: addon, vars: $vars)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3").font(.largeTitle).foregroundStyle(.secondary)
                Text(addon.kind == .extensionPack
                     ? L("This extension has no menu. If you installed it before this update, install it again from the store to get its menu.",
                         "Diese Erweiterung hat kein Menü. Wurde sie vor diesem Update installiert, installiere sie neu aus dem Store, um ihr Menü zu bekommen.")
                     : L("This add-on has no settings.", "Dieses Add-on hat keine Einstellungen."))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 30)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var commandsList: some View {
        List {
            Section {
                if !loaded {
                    ProgressView()
                } else if commands.compactMap({ $0 }).isEmpty {
                    Text(L("This script has no menu commands (or hasn't started yet – reload the page).",
                           "Dieses Skript hat keine Menübefehle (oder ist noch nicht gestartet – Seite neu laden)."))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(commands.enumerated()), id: \.offset) { i, name in
                        if let name {
                            Button {
                                Task {
                                    _ = await ExtensionBridge.call(Browser.shared.current.web ?? WKWebView(),
                                                                   "var l = window.__baGM && window.__baGM[id]; if (l && l[i]) l[i].fn();",
                                                                   ["id": addon.key, "i": i])
                                    ran = name
                                }
                            } label: {
                                HStack {
                                    Text(name)
                                    Spacer()
                                    if ran == name { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
                                }
                            }
                        }
                    }
                }
            } header: {
                Text(L("Menu commands", "Menübefehle"))
            }
        }
        .task {
            let r = await ExtensionBridge.call(Browser.shared.current.web ?? WKWebView(),
                                               "var l = (window.__baGM && window.__baGM[id]) || []; return l.map(function(c){ return c ? c.name : null; });",
                                               ["id": addon.key])
            commands = (r as? [Any])?.map { $0 as? String } ?? []
            loaded = true
        }
    }
}

// MARK: - Extension popup / options page

private struct ExtensionPageView: UIViewRepresentable {
    let addon: Addon
    let path: String
    var onClose: () -> Void
    var onNavigate: (String) -> Void

    final class Coordinator { var loadedPath: String? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(ExtensionFiles.shared, forURLScheme: "baext")
        cfg.userContentController.addUserScript(WKUserScript(source: ExtensionBridge.shim(for: addon, inPopup: true),
                                                             injectionTime: .atDocumentStart, forMainFrameOnly: false))
        cfg.userContentController.addScriptMessageHandler(ExtensionBridge.shared, contentWorld: .page, name: "baext")
        let wv = WKWebView(frame: .zero, configuration: cfg)
        if #available(iOS 16.4, *) { wv.isInspectable = true }
        let bridge = ExtensionBridge.shared
        bridge.menuWebView = wv
        bridge.menuKey = addon.key
        bridge.onClose = onClose
        bridge.onNavigateMenu = onNavigate
        load(wv, context)
        return wv
    }

    func updateUIView(_ wv: WKWebView, context: Context) {
        if context.coordinator.loadedPath != path { load(wv, context) }
    }

    private func load(_ wv: WKWebView, _ context: Context) {
        context.coordinator.loadedPath = path
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if let url = URL(string: "baext://\(addon.key)/\(clean)") { wv.load(URLRequest(url: url)) }
    }

    static func dismantleUIView(_ wv: WKWebView, coordinator: Coordinator) {
        wv.configuration.userContentController.removeScriptMessageHandler(forName: "baext", contentWorld: .page)
        let bridge = ExtensionBridge.shared
        if bridge.menuWebView === wv {
            bridge.menuWebView = nil
            bridge.menuKey = nil
            bridge.onClose = nil
            bridge.onNavigateMenu = nil
        }
    }
}

// MARK: - Userstyle variables

private struct StyleVarsEditor: View {
    let addon: Addon
    @Binding var vars: [StyleVar]

    var body: some View {
        Form {
            Section {
                ForEach($vars) { $v in row($v) }
            } header: {
                Text(L("Style settings", "Style-Einstellungen"))
            } footer: {
                Text(L("Changes apply immediately.", "Änderungen wirken sofort."))
            }
            Section {
                Button(L("Reset to defaults", "Auf Standard zurücksetzen"), role: .destructive) {
                    vars = vars.map { var v = $0; v.value = v.defaultValue; return v }
                }
            }
        }
        .onChange(of: vars) { _, new in AddonStore.shared.updateVars(addon.id, new) }
    }

    @ViewBuilder
    private func row(_ v: Binding<StyleVar>) -> some View {
        let label = v.wrappedValue.label
        switch v.wrappedValue.type {
        case "color":
            ColorPicker(label, selection: Binding(
                get: { Color(cssHex: v.wrappedValue.value) ?? .white },
                set: { v.wrappedValue.value = $0.cssHex }))
        case "checkbox":
            Toggle(label, isOn: Binding(
                get: { ["1", "true", "yes"].contains(v.wrappedValue.value.lowercased()) },
                set: { v.wrappedValue.value = $0 ? "1" : "0" }))
        case "select":
            Picker(label, selection: v.value) {
                ForEach(v.wrappedValue.options ?? [], id: \.value) { Text($0.label).tag($0.value) }
            }
        default:
            HStack {
                Text(label)
                Spacer()
                TextField(label, text: v.value)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

extension Color {
    /// "#RGB", "#RRGGBB", "#RRGGBBAA" or "rgb(a)(…)" → Color.
    init?(cssHex s: String) {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if t.hasPrefix("rgb"), let c = Color.css(t) { self = c; return }
        var h = t.hasPrefix("#") ? String(t.dropFirst()) : t
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
        let hasAlpha = h.count == 8
        let r = Double((v >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = Double((v >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = Double((v >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? Double(v & 0xFF) / 255 : 1
        self = Color(red: r, green: g, blue: b).opacity(a)
    }

    /// "rgb(r, g, b)" / "rgba(r, g, b, a)"
    static func css(_ s: String) -> Color? {
        let n = s.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
        guard n.count >= 3 else { return nil }
        return Color(red: n[0] / 255, green: n[1] / 255, blue: n[2] / 255).opacity(n.count >= 4 ? n[3] : 1)
    }

    var cssHex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        let hex = String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
        return a < 0.999 ? hex + String(format: "%02X", Int(round(a * 255))) : hex
    }
}
