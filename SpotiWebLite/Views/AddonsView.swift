import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// Lists, imports and edits add-ons (userstyles, userscripts, Chrome extensions).
struct AddonsView: View {
    private var store: AddonStore { .shared }
    @State private var showFiles = false
    @State private var showStore = false
    @State private var showURL = false
    @State private var urlText = ""
    @State private var busy = false
    @State private var message: String?
    @State private var editing: Addon?

    var body: some View {
        List {
            if store.addons.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.largeTitle)
                            .foregroundStyle(Color.brand)
                        Text("Noch keine Add-ons").font(.headline)
                        Text("Tippe auf + → Chrome Web Store und installiere Erweiterungen wie am PC. Oder füge ein Spotify-Theme (CSS / .user.css), ein Userskript (.user.js) oder eine .zip/.crx-Datei hinzu.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                Section {
                    ForEach(store.addons) { a in
                        HStack(spacing: 12) {
                            Image(systemName: a.icon)
                                .foregroundStyle(Color.brand)
                                .frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.name).lineLimit(1)
                                Text(a.note ?? a.kindTitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { a.enabled }, set: { store.setEnabled(a.id, $0) }))
                                .labelsHidden()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { editing = a }
                    }
                    .onDelete { idx in
                        for i in idx { store.remove(store.addons[i].id) }
                    }
                } footer: {
                    Text("Skript-Add-ons laden Spotify einmal neu. Themes wirken sofort.")
                }
            }

            Section {
                Label("Skripte und Erweiterungen laufen mit Zugriff auf deine Spotify-Seite. Installiere nur Add-ons aus Quellen, denen du vertraust.", systemImage: "exclamationmark.shield")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Label("Chrome-Erweiterungen: Es laufen nur Inhalts-Skripte und CSS. Popups, Hintergrund-Skripte und die meisten chrome.*-Funktionen gibt es auf iOS nicht.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Add-ons & Themes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showStore = true } label: { Label("Chrome Web Store", systemImage: "bag") }
                    Button { showFiles = true } label: { Label("Datei importieren", systemImage: "folder") }
                    Button { urlText = ""; showURL = true } label: { Label("Von URL laden", systemImage: "link") }
                    Button { importClipboard() } label: { Label("Aus Zwischenablage", systemImage: "doc.on.clipboard") }
                    Divider()
                    Button { editing = Addon(name: "Mein Theme", kind: .style) } label: { Label("Neues CSS-Theme", systemImage: "paintbrush") }
                    Button { editing = Addon(name: "Mein Skript", kind: .script, scripts: [.init(code: "", atStart: false)]) } label: { Label("Neues Skript", systemImage: "curlybraces") }
                } label: {
                    if busy { ProgressView() } else { Image(systemName: "plus") }
                }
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
            message = (added.isEmpty ? "" : "Hinzugefügt: " + added.joined(separator: ", ") + "\n") + errors.joined(separator: "\n")
        }
        .alert("Von URL laden", isPresented: $showURL) {
            TextField("https://…/theme.user.css", text: $urlText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Laden") { importURL() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Direkter Link zu einer .user.css-, .user.js-, .css-, .js-, .zip- oder .crx-Datei.")
        }
        .alert("Add-ons", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .sheet(item: $editing) { a in AddonEditor(addon: a) }
        .sheet(isPresented: $showStore) { ChromeStoreView() }
    }

    private func importClipboard() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            message = "Die Zwischenablage ist leer."
            return
        }
        if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.hasPrefix("http") == true, !text.contains("\n") {
            urlText = url.absoluteString
            importURL()
            return
        }
        do {
            let a = try AddonParser.parseText(text, filename: "Zwischenablage")
            store.upsert(a)
            message = "Hinzugefügt: \(a.name)"
        } catch {
            message = error.localizedDescription
        }
    }

    private func importURL() {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.hasPrefix("http") == true else {
            message = "Ungültige URL."
            return
        }
        busy = true
        Task {
            do {
                let a = try await store.importURL(url)
                message = "Hinzugefügt: \(a.name)" + (a.note.map { "\n\($0)" } ?? "")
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
        _code = State(initialValue: addon.kind == .style ? addon.css : (addon.scripts.first?.code ?? ""))
        isNew = !AddonStore.shared.addons.contains { $0.id == addon.id }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $addon.name)
                }
                if let note = addon.note {
                    Section { Text(note).font(.footnote).foregroundStyle(.secondary) }
                }
                if addon.kind == .extensionPack {
                    Section("Inhalt") {
                        LabeledContent("CSS", value: "\(addon.css.count) Zeichen")
                        LabeledContent("Skripte", value: "\(max(0, addon.scripts.count - 1))")
                        if let s = addon.source { LabeledContent("Quelle", value: s) }
                    }
                } else {
                    Section(addon.kind == .style ? "CSS" : "JavaScript") {
                        TextEditor(text: $code)
                            .font(.caption.monospaced())
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .frame(minHeight: 320)
                        Button("Aus Zwischenablage einfügen") {
                            if let s = UIPasteboard.general.string { code = s }
                        }
                    }
                    if addon.kind == .script {
                        Section {
                            Toggle("Früh starten (document-start)", isOn: Binding(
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
                        Button("Add-on löschen", role: .destructive) {
                            AddonStore.shared.remove(addon.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(addon.kindTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        var a = addon
                        switch a.kind {
                        case .style: a.css = code
                        case .script: a.scripts = [.init(code: code, atStart: a.scripts.first?.atStart ?? false)]
                        case .extensionPack: break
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
