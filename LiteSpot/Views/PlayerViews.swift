import SwiftUI
import AVKit
import MediaPlayer

// MARK: - Mini player (glass capsule; swipe up = open, swipe left/right = skip)

struct MiniPlayer: View {
    var onOpen: () -> Void
    @Environment(PlayerStore.self) private var player

    var body: some View {
        let t = player.track
        HStack(spacing: 10) {
            Artwork(url: t?.coverURL, size: 42, radius: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(t?.name ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(player.isLoading ? "Lädt …" : (t?.artistLine ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 40, height: 40)
                    .contentTransition(.symbolEffect(.replace))
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.body)
                    .frame(width: 34, height: 40)
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { MiniProgress().padding(.horizontal, 18).padding(.bottom, 2) }
        .contentShape(Rectangle())
        .glass(RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: true)
        .onTapGesture { onOpen() }
        .gesture(
            DragGesture(minimumDistance: 18).onEnded { v in
                if v.translation.height < -30 { onOpen() }
                else if v.translation.width < -50 { player.next() }
                else if v.translation.width > 50 { player.previous() }
            }
        )
        .sensoryFeedback(.selection, trigger: t?.uri)
    }
}

/// Thin progress line; redraws once per second only while playing.
private struct MiniProgress: View {
    @Environment(PlayerStore.self) private var player

    var body: some View {
        let duration = Double(max(player.track?.durationMs ?? 1, 1))
        let _ = player.positionEpoch
        TimelineView(.periodic(from: .now, by: player.isPlaying ? 1 : 3600)) { ctx in
            GeometryReader { geo in
                Capsule()
                    .fill(Color.brand.opacity(0.9))
                    .frame(width: geo.size.width * min(1, Double(player.progress(at: ctx.date)) / duration), height: 2)
            }
            .frame(height: 2)
        }
    }
}

// MARK: - Full player

struct PlayerView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var dragX: CGFloat = 0

    var body: some View {
        let t = player.track
        let duration = Double(max(t?.durationMs ?? 1, 1))

        VStack(spacing: 20) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.headline)
                        .frame(width: 40, height: 40)
                        .glassCircle()
                }
                Spacer()
                VStack(spacing: 0) {
                    Text(player.isRemote ? "ÜBER SPOTIFY-APP" : "SPIELT AUF DIESEM IPHONE")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Text(player.isRemote ? (player.remoteDevice ?? "Spotify") : "\(player.engine.quality.rawValue) kbit/s")
                        .font(.caption.weight(.semibold))
                }
                Spacer()
                Menu {
                    if let uri = t?.uri {
                        Button { player.addToQueue(uri) } label: { Label("Nochmal zur Warteschlange", systemImage: "text.line.last.and.arrowtriangle.forward") }
                    }
                    if let id = t?.trackID {
                        ShareLink(item: URL(string: "https://open.spotify.com/track/\(id)")!) { Label("Teilen", systemImage: "square.and.arrow.up") }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .frame(width: 40, height: 40)
                        .glassCircle()
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Artwork(url: t?.coverURL, radius: 18)
                .shadow(color: .black.opacity(0.45), radius: 26, y: 14)
                .scaleEffect(player.isPlaying ? 1 : 0.9)
                .offset(x: dragX)
                .animation(.spring(duration: 0.45, bounce: 0.3), value: player.isPlaying)
                .gesture(
                    DragGesture(minimumDistance: 15)
                        .onChanged { dragX = $0.translation.width * 0.4 }
                        .onEnded { v in
                            if v.translation.width < -70 { player.next() } else if v.translation.width > 70 { player.previous() }
                            withAnimation(.spring(duration: 0.35)) { dragX = 0 }
                        }
                )

            Spacer(minLength: 0)

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t?.name ?? "Nichts läuft")
                        .font(.title2.weight(.bold))
                        .lineLimit(1)
                    Text(t?.artistLine ?? "")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button { player.toggleLike() } label: {
                    Image(systemName: player.isLiked == true ? "heart.fill" : "heart")
                        .font(.title2)
                        .foregroundStyle(player.isLiked == true ? Color.brand : .primary)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.success, trigger: player.isLiked)
            }

            // Progress: interpolated locally, redrawn twice a second only while visible & playing.
            let _ = player.positionEpoch
            TimelineView(.periodic(from: .now, by: player.isPlaying ? 0.5 : 3600)) { ctx in
                let pos = scrub ?? Double(player.progress(at: ctx.date))
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { min(pos, duration) }, set: { scrub = $0 }), in: 0...duration) { editing in
                        if !editing, let s = scrub {
                            player.seek(Int(s))
                            scrub = nil
                        }
                    }
                    HStack {
                        Text(Int(pos).mmss)
                        Spacer()
                        Text("-" + Int(max(0, duration - pos)).mmss)
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button { player.toggleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .foregroundStyle(player.shuffle ? Color.brand : .secondary)
                        .frame(width: 44, height: 44)
                }
                Spacer()
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill").font(.title2)
                        .frame(width: 60, height: 60)
                        .glassCircle()
                }
                Spacer()
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.black)
                        .frame(width: 78, height: 78)
                        .background(.white, in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                Spacer()
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.title2)
                        .frame(width: 60, height: 60)
                        .glassCircle()
                }
                Spacer()
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == 2 ? "repeat.1" : "repeat")
                        .foregroundStyle(player.repeatMode == 0 ? .secondary : Color.brand)
                        .frame(width: 44, height: 44)
                }
            }
            .font(.title3)
            .buttonStyle(.plain)
            .sensoryFeedback(.impact(weight: .light), trigger: player.isPlaying)

            HStack(spacing: 12) {
                SystemVolumeSlider().frame(height: 30)
                RoutePicker().frame(width: 34, height: 34)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 16)
        .tint(.white)
        .background {
            ZStack {
                Color.black
                Artwork(url: t?.coverURL, radius: 0)
                    .scaleEffect(2.3)
                    .blur(radius: 70)
                    .opacity(0.65)
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
        }
        .presentationDragIndicator(.hidden)
    }
}

// MARK: - System volume (hardware buttons stay in sync) + AirPods / AirPlay picker

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = .white
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = UIColor(Color.brand)
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
