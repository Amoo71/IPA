import SwiftUI

// MARK: - Mini player

struct MiniPlayer: View {
    var onOpen: () -> Void
    @Environment(PlayerStore.self) private var player

    var body: some View {
        let t = player.track
        HStack(spacing: 10) {
            Artwork(url: art(t?.album?.images, small: true), size: 36, radius: 6)
            VStack(alignment: .leading, spacing: 0) {
                Text(t?.name ?? "Nichts läuft")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(t?.artistLine ?? "Tippe, um ein Gerät zu wählen")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { Task { await player.togglePlay() } } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 36, height: 36)
                    .contentTransition(.symbolEffect(.replace))
            }
            Button { Task { await player.next() } } label: {
                Image(systemName: "forward.fill")
                    .font(.body)
                    .frame(width: 32, height: 36)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .onTapGesture { t == nil ? player.openDevices() : onOpen() }
    }
}

/// Uses the native iOS 26+ tab bar accessory (Liquid Glass) when built with Xcode 26,
/// otherwise a floating material bar above the tab bar.
struct MiniPlayerHost: ViewModifier {
    @Binding var showPlayer: Bool

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.tabViewBottomAccessory {
                MiniPlayer { showPlayer = true }
            }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            MiniPlayer { showPlayer = true }
                .padding(.vertical, 8)
                .glass(Capsule())
                .padding(.horizontal, 8)
                .padding(.bottom, 54)
        }
    }
}

// MARK: - Full player

struct PlayerView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var volume: Double?

    var body: some View {
        @Bindable var player = player
        let t = player.track
        let duration = Double(max(t?.durationMs ?? 1, 1))

        VStack(spacing: 22) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Artwork(url: art(t?.album?.images), radius: 14)
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                .scaleEffect(player.isPlaying ? 1 : 0.92)
                .animation(.spring(duration: 0.4), value: player.isPlaying)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 4) {
                Text(t?.name ?? "Nichts läuft")
                    .font(.title2.weight(.bold))
                    .lineLimit(1)
                Text(t?.artistLine ?? "")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Progress: interpolated locally, redrawn once per second only while visible & playing.
            TimelineView(.periodic(from: .now, by: player.isPlaying ? 1 : 60)) { ctx in
                let pos = scrub ?? Double(player.progress(at: ctx.date))
                VStack(spacing: 2) {
                    Slider(
                        value: Binding(get: { min(pos, duration) }, set: { scrub = $0 }),
                        in: 0...duration
                    ) { editing in
                        if !editing, let s = scrub {
                            Task { await player.seek(Int(s)); scrub = nil }
                        }
                    }
                    HStack {
                        Text(Int(pos).mmss)
                        Spacer()
                        Text("-" + Int(duration - pos).mmss)
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button { Task { await player.toggleShuffle() } } label: {
                    Image(systemName: "shuffle")
                        .foregroundStyle(player.state?.shuffleState == true ? Color.brand : .secondary)
                }
                Spacer()
                Button { Task { await player.previous() } } label: {
                    Image(systemName: "backward.fill").font(.title2)
                        .frame(width: 58, height: 58)
                        .glassCircle()
                }
                Spacer()
                Button { Task { await player.togglePlay() } } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.black)
                        .frame(width: 76, height: 76)
                        .background(.white, in: Circle())
                        .glassCircle()
                        .contentTransition(.symbolEffect(.replace))
                }
                Spacer()
                Button { Task { await player.next() } } label: {
                    Image(systemName: "forward.fill").font(.title2)
                        .frame(width: 58, height: 58)
                        .glassCircle()
                }
                Spacer()
                Button { Task { await player.cycleRepeat() } } label: {
                    Image(systemName: player.state?.repeatState == "track" ? "repeat.1" : "repeat")
                        .foregroundStyle(player.state?.repeatState == "off" || player.state == nil ? .secondary : Color.brand)
                }
            }
            .font(.title3)
            .buttonStyle(.plain)

            // On this iPhone the hardware volume buttons control loudness; the slider is for remote devices.
            if !player.isLocal, let d = player.state?.device, d.supportsVolume != false, let v = d.volumePercent {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { volume ?? Double(v) }, set: { volume = $0 }), in: 0...100) { editing in
                        if !editing, let vol = volume {
                            Task { await player.setVolume(Int(vol)); volume = nil }
                        }
                    }
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                .font(.caption)
            }

            Button { player.openDevices() } label: {
                Label(player.isLocal ? "Dieses iPhone" : (player.state?.device?.name ?? "Gerät wählen"),
                      systemImage: player.isLocal ? "iphone" : (player.state?.device?.icon ?? "hifispeaker.2"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.brand)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glass(Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
        .tint(.white)
        .background {
            ZStack {
                Color.black
                Artwork(url: art(t?.album?.images, small: true), radius: 0)
                    .scaleEffect(2.2)
                    .blur(radius: 70)
                    .opacity(0.6)
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $player.showDevices) { DevicesSheet() }
        .task { await player.refresh() }
    }
}

// MARK: - Devices

struct DevicesSheet: View {
    @Environment(PlayerStore.self) private var player

    var body: some View {
        NavigationStack {
            List {
                if player.engine.isReady {
                    Section {
                        Button { Task { await player.playHere() } } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "iphone").font(.title3).frame(width: 30).foregroundStyle(Color.brand)
                                VStack(alignment: .leading) {
                                    Text("Dieses iPhone").foregroundStyle(Color.brand)
                                    Text("Eingebaute Wiedergabe · \(player.engine.quality.rawValue) kbit/s")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if player.isLocal { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } else if !player.engine.hasCredentials {
                    Section { EngineCard().listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                }
                ForEach(player.devices.filter { $0.name != Engine.deviceName && $0.id != player.engine.deviceID }, id: \.self) { d in
                    Button { Task { await player.select(d) } } label: {
                        HStack(spacing: 14) {
                            Image(systemName: d.icon)
                                .font(.title3)
                                .frame(width: 30)
                                .foregroundStyle(d.isActive ? Color.brand : .primary)
                            VStack(alignment: .leading) {
                                Text(d.name).foregroundStyle(d.isActive ? Color.brand : .primary)
                                Text(d.isActive ? "Spielt hier" : d.type.capitalized)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if d.isActive { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
                        }
                    }
                    .buttonStyle(.plain)
                }
                Section {
                } footer: {
                    Text("Andere Geräte (PC, Lautsprecher, TV) erscheinen hier, sobald dort Spotify läuft.")
                }
            }
            .navigationTitle("Gerät wählen")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await player.loadDevices() }
            .task { await player.loadDevices() }
        }
        .presentationDetents([.medium, .large])
    }
}
