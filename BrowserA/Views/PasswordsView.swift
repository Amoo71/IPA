import SwiftUI
import UniformTypeIdentifiers

private struct Blob: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data
    init(_ d: Data) { data = d }
    init(configuration c: ReadConfiguration) throws { data = c.file.regularFileContents ?? Data() }
    func fileWrapper(configuration c: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

@MainActor private func copy(_ s: String) {
    // leaves the clipboard after a minute and doesn't travel to other devices
    UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: s]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
    Toast.show(L("Copied for 1 minute", "Für 1 Minute kopiert"), icon: "doc.on.doc.fill")
}

struct PasswordsView: View {
    @State private var query = ""
    @State private var new = false
    @State private var importing = false
    @State private var exporting = false
    @State private var doc: Blob?
    @State private var pass = ""
    @State private var askExport = false
    @State private var backup: Data?
    @State private var busy = false
    @State private var over = false

    var body: some View {
        let v = Vault.shared
        Group {
            if let p = v.problem {
                ContentUnavailableView { Label(L("Vault can't be opened", "Tresor lässt sich nicht öffnen"), systemImage: "lock.trianglebadge.exclamationmark") } description: { Text(p) } actions: {
                    Button(L("Start with an empty vault", "Mit leerem Tresor neu anfangen"), role: .destructive) { over = true }
                }
            } else if v.unlocked { list(v) } else {
                ContentUnavailableView { Label(L("Passwords are locked", "Passwörter sind gesperrt"), systemImage: "lock.fill") } actions: { Button(L("Unlock", "Entsperren")) { Task { _ = await v.unlock() } }.buttonStyle(.borderedProminent) }
            }
        }
        .overlay { if busy { ProgressView().controlSize(.large).padding(30).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20)) } }
        .navigationTitle(L("Passwords", "Passwörter"))
        .task { _ = await v.unlock() }
        .sheet(isPresented: $new) { NavigationStack { LoginView(login: Login(host: SiteStore.key(Browser.shared.current.url) ?? "", user: "", password: VaultCrypto.password()), fresh: true) } }
        .confirmationDialog(L("All saved logins and passkeys will be lost.", "Alle gespeicherten Logins und Passkeys gehen verloren."), isPresented: $over, titleVisibility: .visible) { Button(L("Start over", "Neu anfangen"), role: .destructive) { v.startOver() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText, .data]) { r in if case .success(let u) = r { take(u) } }
        .fileExporter(isPresented: $exporting, document: doc, contentType: .data, defaultFilename: "BrowserA-Passwords.bavault") { _ in doc = nil }
        .alert(L("Password for the backup", "Passwort für das Backup"), isPresented: $askExport) {
            SecureField(L("At least 8 characters", "Mindestens 8 Zeichen"), text: $pass)
            Button("OK") { let p = pass; pass = ""; guard p.count >= 8 else { Toast.show(L("At least 8 characters", "Mindestens 8 Zeichen"), icon: "exclamationmark.triangle.fill"); return }; run { doc = Blob(try await v.export(passphrase: p)); exporting = true } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { pass = "" }
        } message: { Text(L("Without it nobody can open the file – you neither.", "Ohne dieses Passwort kann niemand die Datei öffnen – auch du nicht.")) }
        .alert(L("Password of the backup", "Passwort des Backups"), isPresented: Binding(get: { backup != nil }, set: { if !$0 { backup = nil } })) {
            SecureField("", text: $pass)
            Button("OK") { let p = pass, d = backup; pass = ""; if let d { run { let n = try await v.importBackup(d, passphrase: p); Toast.show(L("\(n) entries restored", "\(n) Einträge wiederhergestellt"), icon: "checkmark.circle.fill") } } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { pass = "" }
        }
    }

    private func run(_ f: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task { do { try await f() } catch { Toast.show(L("That didn't work – wrong password or file?", "Hat nicht geklappt – falsches Passwort oder falsche Datei?"), icon: "exclamationmark.triangle.fill") }; busy = false }
    }
    private func take(_ u: URL) {
        let a = u.startAccessingSecurityScopedResource()
        defer { if a { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u) else { return }
        if u.pathExtension.lowercased() == "csv" || u.pathExtension.lowercased() == "txt" {
            do { let n = try Vault.shared.importCSV(String(decoding: d, as: UTF8.self)); Toast.show(L("\(n) logins imported", "\(n) Logins importiert"), icon: "checkmark.circle.fill") }
            catch { Toast.show(L("No logins found in this file", "Keine Logins in dieser Datei gefunden"), icon: "exclamationmark.triangle.fill") }
        } else { backup = d }
    }

    private func list(_ v: Vault) -> some View {
        let l = v.logins.filter { query.isEmpty || $0.host.localizedCaseInsensitiveContains(query) || $0.user.localizedCaseInsensitiveContains(query) }.sorted { $0.host < $1.host }
        let k = v.passkeys.filter { query.isEmpty || $0.rp.localizedCaseInsensitiveContains(query) || $0.user.localizedCaseInsensitiveContains(query) }
        let twice = Dictionary(grouping: v.logins, by: \.password).values.filter { $0.count > 1 }.reduce(0) { $0 + $1.count }
        return List {
            if query.isEmpty {
                Section {
                    Label { VStack(alignment: .leading, spacing: 2) {
                        Text(v.quantum ? L("Quantum-safe encryption", "Quantensichere Verschlüsselung") : v.weak ? L("Basic protection", "Einfacher Schutz") : L("Strong encryption", "Starke Verschlüsselung")).font(.subheadline.weight(.semibold))
                        Text(v.quantum ? "AES-256-GCM · ML-KEM-768 + P-256 · Secure Enclave" : v.weak ? L("AES-256-GCM. This installation can't use the Secure Enclave, only iOS' file encryption.", "AES-256-GCM. Diese Installation kann die Secure Enclave nicht nutzen, nur die Datei-Verschlüsselung von iOS.") : "AES-256-GCM · P-256 · Secure Enclave").font(.caption).foregroundStyle(.secondary)
                    } } icon: { Image(systemName: "lock.shield.fill").foregroundStyle(Appearance.shared.brandStyle) }
                    if twice > 0 { Label(L("\(twice) logins share a password", "\(twice) Logins haben dasselbe Passwort"), systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
                }
            }
            if !k.isEmpty {
                Section("Passkeys") {
                    ForEach(k) { p in HStack(spacing: 12) { SiteIcon(url: URL(string: "https://" + p.rp), title: p.rp, size: 32); VStack(alignment: .leading) { Text(p.rp).font(.subheadline.weight(.medium)); Text(p.user).font(.caption).foregroundStyle(.secondary) }; Spacer(); Image(systemName: "person.badge.key.fill").foregroundStyle(Color.brand) } }
                        .onDelete { i in i.map { k[$0] }.forEach { v.delete($0) } }
                }
            }
            Section("Logins") {
                ForEach(l) { x in
                    NavigationLink { LoginView(login: x) } label: { HStack(spacing: 12) { SiteIcon(url: URL(string: "https://" + x.host), title: x.host, size: 32); VStack(alignment: .leading) { Text(x.host).font(.subheadline.weight(.medium)); Text(x.user.isEmpty ? "–" : x.user).font(.caption).foregroundStyle(.secondary) } } }
                        .swipeActions(edge: .leading) { Button { copy(x.password) } label: { Image(systemName: "key.fill") }.tint(Color.brand) }
                }
                .onDelete { i in i.map { l[$0] }.forEach { v.delete($0) } }
                if v.logins.isEmpty { Text(L("Logins are saved by themselves when you sign in somewhere.", "Logins werden von selbst gespeichert, wenn du dich irgendwo anmeldest.")).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .searchable(text: $query)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button { new = true } label: { Label(L("New login", "Neuer Login"), systemImage: "plus") }
                    Button { importing = true } label: { Label(L("Import (Chrome, Safari, … CSV or backup)", "Importieren (Chrome, Safari, … CSV oder Backup)"), systemImage: "square.and.arrow.down") }
                    Button { askExport = true } label: { Label(L("Encrypted backup", "Verschlüsseltes Backup"), systemImage: "lock.doc") }
                    Button { v.lock() } label: { Label(L("Lock now", "Jetzt sperren"), systemImage: "lock") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
}

struct LoginView: View {
    @State var login: Login
    var fresh = false
    @State private var show = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                field("Website", $login.host)
                field(L("User", "Benutzer"), $login.user)
                HStack {
                    if show { TextField(L("Password", "Passwort"), text: $login.password).font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled() } else { SecureField(L("Password", "Passwort"), text: $login.password) }
                    Button { show.toggle() } label: { Image(systemName: show ? "eye.slash" : "eye") }.buttonStyle(.borderless)
                    Button { copy(login.password) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
                }
                Button { login.password = VaultCrypto.password(); show = true } label: { Label(L("New strong password", "Neues starkes Passwort"), systemImage: "wand.and.stars") }
            }
            Section {
                field(L("2FA key or otpauth:// link", "2FA-Schlüssel oder otpauth://-Link"), $login.totp)
                if !login.totp.isEmpty {
                    TimelineView(.periodic(from: .now, by: 1)) { c in
                        if let t = VaultCrypto.totp(login.totp, at: c.date) {
                            Button { copy(t.code) } label: { HStack { Text(t.code).font(.title2.monospacedDigit().weight(.semibold)); Spacer(); Text("\(t.left) s").foregroundStyle(.secondary).monospacedDigit() } }
                        } else { Text(L("That key isn't valid", "Dieser Schlüssel ist ungültig")).font(.footnote).foregroundStyle(.red) }
                    }
                }
            } header: { Text(L("One-time code", "Einmal-Code")) }
            Section(L("Note", "Notiz")) { TextField("", text: $login.note, axis: .vertical).lineLimit(2...8) }
            if !fresh {
                Section {
                    Button { Panels.shared.sheet = nil; if let u = URL(string: "https://" + login.host) { Browser.shared.newTab(u) } } label: { Label(L("Open website", "Website öffnen"), systemImage: "safari") }
                    Button(role: .destructive) { Vault.shared.delete(login); dismiss() } label: { Label(L("Delete", "Löschen"), systemImage: "trash") }
                }
            }
        }
        .navigationTitle(login.host.isEmpty ? L("New login", "Neuer Login") : login.host)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L("Save", "Sichern")) {
                    var l = login
                    l.host = SiteStore.key(URL(string: l.host.contains("://") ? l.host : "https://" + l.host)) ?? l.host
                    l.changed = Date()
                    Vault.shared.upsert(l); dismiss()
                }
                .disabled(login.host.isEmpty || login.password.isEmpty)
            }
            if fresh { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { dismiss() } } }
        }
    }
    private func field(_ t: String, _ b: Binding<String>) -> some View {
        HStack { TextField(t, text: b).textInputAutocapitalization(.never).autocorrectionDisabled(); if !b.wrappedValue.isEmpty { Button { copy(b.wrappedValue) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless) } }
    }
}

/// Cards at the bottom of the page: save this login? which account? passkey?
struct VaultCards: View {
    private var look: Appearance { .shared }
    var body: some View {
        let a = Autofill.shared, v = Vault.shared
        let on = v.ask != nil || a.choosing != nil || a.save != nil
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)            // always as big as the screen, so nothing grows out of a zero-size frame
            if v.ask != nil || a.choosing != nil { Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { v.ask?.answer(nil, false); a.choosing = nil }.transition(.opacity) }
            if on {
                Group {
                    if let q = v.ask { passkey(q) } else if let l = a.choosing { choose(l) } else if let s = a.save { save(s) }
                }
                .frame(maxWidth: 460).padding(.horizontal, 14)
                .padding(.bottom, (v.ask == nil && a.choosing == nil && !look.barStyle.top) ? BarView.height + 24 : 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(look.spring, value: on)
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 14) { c() }.padding(20).frame(maxWidth: .infinity).glass(RoundedRectangle(cornerRadius: 30, style: .continuous), shadow: true, surface: .banners)
    }
    private func main(_ t: String, _ f: @escaping () -> Void) -> some View { Button { tick(); f() } label: { Text(t).font(.headline).frame(maxWidth: .infinity).frame(height: 48).background(look.brandStyle, in: Capsule()).foregroundStyle(.black) }.buttonStyle(BubbleButtonStyle()) }
    private func side(_ t: String, _ f: @escaping () -> Void) -> some View { Button(t) { tick(); f() }.font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75)) }

    private func passkey(_ q: Vault.Ask) -> some View {
        card {
            Image(systemName: "person.badge.key.fill").font(.system(size: 36)).foregroundStyle(look.brandStyle)
            Text(q.choices.isEmpty ? L("Create a passkey?", "Passkey erstellen?") : L("Sign in with a passkey", "Mit Passkey anmelden")).font(.title3.weight(.bold))
            Text(q.rp + (q.user.isEmpty ? "" : "\n" + q.user)).font(.subheadline).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
            if q.choices.isEmpty { main(L("Create", "Erstellen")) { q.answer(nil, true) } }
            else { ForEach(q.choices.prefix(5)) { p in main(p.user.isEmpty ? p.rp : p.user) { q.answer(p, true) } } }
            side(L("Cancel", "Abbrechen")) { q.answer(nil, false) }
        }
    }
    private func choose(_ l: [Login]) -> some View {
        card {
            Text(L("Which account?", "Welcher Account?")).font(.title3.weight(.bold))
            ScrollView { VStack(spacing: 8) { ForEach(l) { x in
                Button { tick(); Autofill.shared.choosing = nil; Autofill.shared.fill(x, auto: false) } label: {
                    HStack(spacing: 12) { SiteIcon(url: URL(string: "https://" + x.host), title: x.host, size: 32); VStack(alignment: .leading) { Text(x.user.isEmpty ? "–" : x.user).font(.subheadline.weight(.semibold)); Text(x.host).font(.caption).foregroundStyle(.white.opacity(0.6)) }; Spacer() }.padding(10).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16)).contentShape(Rectangle())
                }.buttonStyle(RowButtonStyle())
            } } }.frame(maxHeight: min(300, CGFloat(l.count) * 62))
            side(L("Cancel", "Abbrechen")) { Autofill.shared.choosing = nil }
        }
    }
    private func save(_ s: Autofill.Save) -> some View {
        card {
            Label(s.update ? L("Update password?", "Passwort aktualisieren?") : L("Save login?", "Login speichern?"), systemImage: "key.fill").font(.headline)
            Text((SiteStore.key(s.url) ?? "") + (s.user.isEmpty ? "" : " · " + s.user)).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            main(L("Save", "Speichern")) { Vault.shared.remember(s.url, s.user, s.password); Autofill.shared.save = nil; Toast.show(L("Login saved", "Login gespeichert"), icon: "key.fill") }
            HStack(spacing: 30) { side(L("Not now", "Nicht jetzt")) { Autofill.shared.save = nil }; side(L("Never here", "Hier nie")) { Vault.shared.neverFor(s.url); Autofill.shared.save = nil } }
        }
    }
}
