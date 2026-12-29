import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// Lists, imports and edits add-ons; each add-on with a menu gets a menu button.
struct AddonsView: View {
    private var store: AddonStore { .shared }
    @State private var showFiles = false
    @State private var showStore = false
    @State private var showURL = false
    @State private var urlText = ""
    @State private var busy = false
    @State private var message: String?
    @State private var editing: Addon?
    @State private var menu: Addon?

    var body: some View {
        List {
            if store.addons.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "puzzlepiece.extension").font(.largeTitle).foregroundStyle(Color.brand)
                        Text(L("No add-ons yet", "Noch keine Add-ons")).font(.headline)
                        Text(L("Tap + → Chrome Web Store and install extensions like on a computer. Or add a website theme (CSS / .user.css), a userscript (.user.js) or a .zip/.crx/.xpi file.",
                               "Tippe auf + → Chrome Web Store und installiere Erweiterungen wie am PC. Oder füge ein Website-Theme (CSS / .user.css), ein Userskript (.user.js) oder eine .zip/.crx/.xpi-Datei hinzu."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                Section {
                    ForEach(store.addons) { a in row(a) }
                        .onDelete { idx in for id in idx.map({ store.addons[$0].id }) { store.remove(id) } }
                        .onMove { from, to in store.move(from: from, to: to) }
                } footer: {
                    Text(L("Tap the slider icon to open an add-on's menu. Script add-ons reload the page once; themes apply instantly.",
                           "Regler-Symbol öffnet das Menü eines Add-ons. Skript-Add-ons laden die Seite einmal neu, Themes wirken sofort."))
                }
            }

            Section {
                Label(L("Scripts and extensions can access the websites you visit. Only install add-ons from sources you trust.",
                        "Skripte und Erweiterungen haben Zugriff auf die Websites, die du besuchst. Installiere nur Add-ons aus Quellen, denen du vertraust."),
                      systemImage: "exclamationmark.shield")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Label(L("With iOS 18.4 and later extensions run fully: background scripts, menus and blocking rules. On older systems only their page scripts, CSS and menu work.",
                        "Ab iOS 18.4 laufen Erweiterungen vollständig: Hintergrund-Skripte, Menüs und Blockier-Regeln. Auf älteren Systemen nur Seiten-Skripte, CSS und Menü."),
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(L("Add-ons & themes", "Add-ons & Themes"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showStore = true } label: { Label("Chrome Web Store", systemImage: "bag") }
                    Button { showFiles = true } label: { Label(L("Import file", "Datei importieren"), systemImage: "folder") }
                    Button { urlText = ""; showURL = true } label: { Label(L("Load from URL", "Von URL laden"), systemImage: "link") }
                    Button { importClipboard() } label: { Label(L("From clipboard", "Aus Zwischenablage"), systemImage: "doc.on.clipboard") }
                    Divider()
                    Button { editing = Addon(name: L("My theme", "Mein Theme"), kind: .style) } label: {
                        Label(L("New CSS theme", "Neues CSS-Theme"), systemImage: "paintbrush")
                    }
                    Button { editing = Addon(name: L("My script", "Mein Skript"), kind: .script, scripts: [.init(code: "", atStart: false)]) } label: {
                        Label(L("New script", "Neues Skript"), systemImage: "curlybraces")
                    }
                } label: {
                    if busy { ProgressView() } else { Image(systemName: "plus") }
                }
            }
            if !store.addons.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            var added: [String] = []
            var errors: [String] = []
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    added.append(try store.importData(data, filename: url.lastPathComponent, source: url.lastPathComponent).name)
                } catch {
                    errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            message = (added.isEmpty ? "" : L("Added: ", "Hinzugefügt: ") + added.joined(separator: ", ") + "\n") + errors.joined(separator: "\n")
        }
        .alert(L("Load from URL", "Von URL laden"), isPresented: $showURL) {
            TextField("https://…/theme.user.css", text: $urlText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(L("Load", "Laden")) { importURL() }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Direct link to a .user.css, .user.js, .css, .js, .zip or .crx file.", "Direkter Link zu einer .user.css-, .user.js-, .css-, .js-, .zip- oder .crx-Datei."))
        }
        .alert("Add-ons", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .sheet(item: $editing) { a in AddonEditor(addon: a) }
        .sheet(item: $menu) { a in AddonMenuView(addon: a) }
        .sheet(isPresented: $showStore) { ChromeStoreView() }
    }

    private func row(_ a: Addon) -> some View {
        HStack(spacing: 12) {
            Image(systemName: a.icon).foregroundStyle(Color.brand).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name).lineLimit(1)
                Text(WebExtHost.problem(a.key) ?? a.note ?? a.kindTitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .contentShape(Rectangle())
            .onTapGesture { editing = a }
            Spacer()
            if a.hasMenu {
                Button { if !(a.kind == .extensionPack && WebExtHost.press(a.key)) { menu = a } } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.brand)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L("Open menu", "Menü öffnen"))
            }
            Toggle("", isOn: Binding(get: { a.enabled }, set: { store.setEnabled(a.id, $0) })).labelsHidden()
        }
    }

    private func importClipboard() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            message = L("The clipboard is empty.", "Die Zwischenablage ist leer.")
            return
        }
        if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.hasPrefix("http") == true, !text.contains("\n") {
            urlText = url.absoluteString
            importURL()
            return
        }
        do {
            let a = try AddonParser.parseText(text, filename: L("Clipboard", "Zwischenablage"))
            store.upsert(a)
            message = L("Added: ", "Hinzugefügt: ") + a.name
        } catch {
            message = error.localizedDescription
        }
    }

    private func importURL() {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.hasPrefix("http") == true else {
            message = L("Invalid URL.", "Ungültige URL.")
            return
        }
        busy = true
        Task {
            do {
                let a = try await store.importURL(url)
                message = L("Added: ", "Hinzugefügt: ") + a.name + (a.note.map { "\n\($0)" } ?? "")
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}

/// Rename, view or edit an add-on's code.
private struct AddonEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var addon: Addon
    @State private var code: String
    private let isNew: Bool

    init(addon: Addon) {
        _addon = State(initialValue: addon)
        _code = State(initialValue: addon.kind == .style ? (addon.raw ?? addon.css) : (addon.scripts.first?.code ?? ""))
        isNew = !AddonStore.shared.addons.contains { $0.id == addon.id }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("Name", "Name")) { TextField(L("Name", "Name"), text: $addon.name) }
                if let note = addon.note {
                    Section { Text(note).font(.footnote).foregroundStyle(.secondary) }
                }
                if addon.kind == .extensionPack {
                    Section(L("Contents", "Inhalt")) {
                        LabeledContent("CSS", value: "\(addon.css.count) " + L("characters", "Zeichen"))
                        LabeledContent(L("Scripts", "Skripte"), value: "\(addon.scripts.count)")
                        LabeledContent(L("Menu", "Menü"), value: addon.popup != nil || addon.options != nil ? "✓" : "–")
                        if let s = addon.source { LabeledContent(L("Source", "Quelle"), value: s) }
                    }
                } else {
                    Section(addon.kind == .style ? "CSS" : "JavaScript") {
                        TextEditor(text: $code)
                            .font(.caption.monospaced())
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .frame(minHeight: 320)
                        Button(L("Paste from clipboard", "Aus Zwischenablage einfügen")) {
                            if let s = UIPasteboard.general.string { code = s }
                        }
                    }
                    if addon.kind == .script {
                        Section {
                            Toggle(L("Start early (document-start)", "Früh starten (document-start)"), isOn: Binding(
                                get: { addon.scripts.first?.atStart ?? false },
                                set: { on in
                                    if addon.scripts.isEmpty { addon.scripts = [.init(code: code, atStart: on)] }
                                    else { addon.scripts[0].atStart = on }
                                }))
                        }
                    }
                }
                if !isNew {
                    Section {
                        Button(L("Delete add-on", "Add-on löschen"), role: .destructive) {
                            AddonStore.shared.remove(addon.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(addon.kindTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save", "Sichern")) {
                        var a = addon
                        switch a.kind {
                        case .style:
                            if a.raw != nil || code.contains("==UserStyle==") {
                                let parsed = AddonParser.userStyle(code, filename: a.name)
                                a.raw = code
                                a.vars = parsed.vars.map { new in
                                    new.map { v in var v = v; if let o = addon.vars?.first(where: { $0.name == v.name }) { v.value = o.value }; return v }
                                }
                                a.css = AddonParser.buildStyle(code, vars: a.vars ?? [])
                            } else {
                                a.css = code
                            }
                        case .script:
                            a.scripts = [.init(code: code, atStart: a.scripts.first?.atStart ?? false)]
                            if code.contains("==UserScript==") { a.isUserScript = true }
                        case .extensionPack:
                            break
                        }
                        AddonStore.shared.upsert(a)
                        dismiss()
                    }
                }
            }
        }
        .tint(Color.brand)
    }
}
