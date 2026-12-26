import SwiftUI
import UIKit
import MediaPlayer
import AVKit

/// Colours and a tiny pre-blurred copy of the current cover (computed once per track).
@MainActor
enum Artwork {
    struct Info: @unchecked Sendable { let colors: [Color]; let backdrop: UIImage }
    private static var cache: [URL: Info] = [:]
    static func clearCache() { cache.removeAll() }

    static func info(_ url: URL?) async -> Info? {
        guard let url else { return nil }
        if let c = cache[url] { return c }
        // download + decode + colour maths off the main thread (opening the player used to stutter here)
        let made: Info? = await Task.detached(priority: .userInitiated) { () -> Info? in
            guard let data = try? await URLSession.shared.data(from: url).0, let img = UIImage(data: data),
                  let cg = img.cgImage else { return nil }
            // 16×16 is plenty: stretched up it is a smooth blur for free, and it gives the colours.
            let w = 16, h = 16
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let ok = px.withUnsafeMutableBytes { buf -> Bool in
                guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.interpolationQuality = .medium
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            func avg(rows: Range<Int>) -> Color {
                var r = 0, g = 0, b = 0, n = 0
                for y in rows { for x in 0..<w { let i = (y * w + x) * 4; r += Int(px[i]); g += Int(px[i + 1]); b += Int(px[i + 2]); n += 1 } }
                let c = UIColor(red: CGFloat(r) / CGFloat(255 * n), green: CGFloat(g) / CGFloat(255 * n), blue: CGFloat(b) / CGFloat(255 * n), alpha: 1)
                var hh: CGFloat = 0, ss: CGFloat = 0, bb: CGFloat = 0, aa: CGFloat = 0
                c.getHue(&hh, saturation: &ss, brightness: &bb, alpha: &aa)
                // a bit richer and darker so white text stays readable
                return Color(hue: hh, saturation: min(1, ss * 1.15), brightness: min(0.62, bb * 0.85))
            }
            let top = avg(rows: 0..<(h / 2)), bottom = avg(rows: (h / 2)..<h)
            let small = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).image { _ in
                img.draw(in: CGRect(x: 0, y: 0, width: 12, height: 12))
            }
            return Info(colors: [top, bottom], backdrop: small)
        }.value
        guard let made else { return nil }
        if cache.count >= 40 { cache.removeAll(keepingCapacity: true) }   // bounded: long sessions don't pile up
        cache[url] = made
        return made
    }
}

/// Our own full player for the web player – every colour, button and size is customizable.
struct NowPlayingView: View {
    var onClose: () -> Void

    @State private var dragY: CGFloat = 0
    @State private var swipeX: CGFloat = 0
    @State private var axis: Axis?
    @State private var closing = false
    @GestureState private var dragging = false
    @State private var artistChoice: [ArtistRef] = []
    @State private var findingArtist = false
    @State private var heartPressed = false
    @State private var heartTaps = 0
    @State private var scrub: Double?
    @State private var art: Artwork.Info?

    private struct ArtKey: Equatable { let url: URL?; let net: Int }

    private var look: Appearance { .shared }
    private var web: WebPlayer { .shared }

    var body: some View {
        let s = Playback.state
        GeometryReader { geo in
            ZStack {
                VStack(spacing: 0) {
                    header
                    Spacer(minLength: 8)
                    // never pushes the controls off screen (small iPhones, large text, volume row)
                    artwork(s, width: geo.size.width - 48,
                            maxSide: geo.size.height - (look.playerVolume ? 380 : 330))
                    Spacer(minLength: 18)
                    titleRow(s)
                    progress(s).padding(.top, 18)
                    controls(s).padding(.top, 8)
                    if look.playerVolume {
                        HStack(spacing: 12) {
                            Image(systemName: "speaker.fill").font(.caption).foregroundStyle(.white.opacity(0.7))
                            VolumeSlider().frame(height: 30)
                            RoutePicker().frame(width: 34, height: 34)
                        }
                        .padding(.top, 14)
                    }
                    Spacer(minLength: 12)
                }
                .padding(.horizontal, 24)
                .padding(.top, geo.safeAreaInsets.top > 0 ? 4 : 16)
                .frame(width: geo.size.width, height: geo.size.height)   // never wider than the screen
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background {                           // a big blurred cover must not stretch the layout
            background
                .clipShape(RoundedRectangle(cornerRadius: dragY > 0 ? 44 : 0, style: .continuous))
                .ignoresSafeArea()
        }
        .foregroundStyle(.white)
        .offset(y: max(0, dragY))
        .gesture(drag)
        // a drag the system takes away (call, notification centre) must not leave the player half open
        .onChange(of: dragging) { _, on in
            if !on && !closing { withAnimation(look.spring) { dragY = 0; swipeX = 0 }; axis = nil }
        }
        // opened again while it was still sliding away
        .onChange(of: web.showPlayer) { _, on in if on { closing = false; axis = nil; withAnimation(look.spring) { dragY = 0; swipeX = 0 } } }
        .confirmationDialog(L("Go to artist", "Zum Künstler"), isPresented: Binding(get: { !artistChoice.isEmpty }, set: { if !$0 { artistChoice = [] } }), titleVisibility: .visible) {
            ForEach(artistChoice) { a in Button(a.name) { web.show("/artist/" + a.spotifyID) } }
        }
        .task(id: ArtKey(url: s?.artwork, net: art == nil ? Net.shared.generation : 0)) {
            let info = await Artwork.info(s?.artwork)
            if !Task.isCancelled { withAnimation(.smooth(duration: 0.4)) { art = info } }
        }
        .statusBarHidden(false)
    }

    /// Down = close, sideways = next / previous song. One gesture, so the two never fight.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($dragging) { _, on, _ in on = true }
            .onChanged { v in
                if axis == nil { axis = abs(v.translation.width) > abs(v.translation.height) ? .horizontal : .vertical }
                if axis == .vertical { dragY = max(0, v.translation.height) } else { swipeX = v.translation.width }
            }
            .onEnded { v in
                if axis == .vertical {
                    if v.translation.height > 130 || v.predictedEndTranslation.height > 320 { closing = true; onClose() }
                } else if abs(v.translation.width) > 80 || abs(v.predictedEndTranslation.width) > 260 {
                    if look.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                    Playback.command(v.translation.width < 0 ? "next" : "prev")
                }
            }
    }

    // MARK: Artist

    /// Opens the artist's page; several artists → choose.
    private func openArtist(_ s: WebPlayer.State) {
        guard !Playback.local, !s.artist.isEmpty, !findingArtist else { return }
        if look.haptics { UISelectionFeedbackGenerator().selectionChanged() }
        func go(_ list: [ArtistRef]) {
            if list.count == 1 { web.show("/artist/" + list[0].spotifyID) } else { artistChoice = list }
        }
        if !s.artists.isEmpty { go(s.artists); return }
        func search() {
            let first = s.artist.components(separatedBy: ", ").first ?? s.artist
            var ok = CharacterSet.urlPathAllowed
            ok.remove(charactersIn: "/")
            web.show("/search/" + (first.addingPercentEncoding(withAllowedCharacters: ok) ?? first) + "/artists")
        }
        guard SpotifyAccount.shared.canLoad, Net.shared.online else { search(); return }
        findingArtist = true
        Task {
            let info = try? await LibraryStore.shared.resolve(PickTrack(s), artists: true)
            findingArtist = false
            guard web.showPlayer, Playback.state?.title == s.title else { return }     // closed or next song meanwhile
            if let a = info?.artists, !a.isEmpty { go(a) } else { search() }
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private var background: some View {
        ZStack {
            Color.black
            if look.playerBlur, let img = art?.backdrop {
                Color.clear.overlay {
                    Image(uiImage: img).resizable().interpolation(.high).scaledToFill().opacity(0.9)
                }
                .clipped()
            }
            if let style = look.playerFill.style(cover: art?.colors) {
                Rectangle().fill(style).opacity(look.playerBlur && art != nil ? 0.72 : 1)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
        }
    }

    private var header: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "chevron.down").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(BubbleButtonStyle())
            .accessibilityLabel(L("Close player", "Player schließen"))
            Spacer()
            Capsule().fill(.white.opacity(0.35)).frame(width: 38, height: 5)
            Spacer()
            Menu {
                Section(L("Sleep timer", "Schlaf-Timer")) {
                    ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) min") { SleepTimer.shared.start(minutes: m) } }
                    if SleepTimer.shared.endDate != nil { Button(L("Cancel timer", "Timer abbrechen"), role: .destructive) { SleepTimer.shared.cancel() } }
                }
            } label: {
                Image(systemName: SleepTimer.shared.endDate == nil ? "ellipsis" : "moon.zzz.fill")
                    .font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
            }
        }
    }

    private func artwork(_ s: WebPlayer.State?, width: CGFloat, maxSide: CGFloat) -> some View {
        let side = max(120, min(width * look.artworkScale, maxSide))
        let radius = look.artworkRadius
        return Group {
            if let url = s?.artwork {
                CachedImage(url: url, maxPixel: 900, fade: true)
            } else {
                Color.white.opacity(0.08).overlay(Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.white.opacity(0.5)))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: .black.opacity(look.artworkShadow ? 0.45 : 0), radius: 24, y: 12)
        .scaleEffect(s?.playing == false ? 0.94 : 1)
        .animation(look.spring, value: s?.playing)
        .offset(x: swipeX * 0.55)
        .rotationEffect(.degrees(Double(swipeX) / 60), anchor: .bottom)
        .opacity(1 - min(0.45, abs(swipeX) / 500))
        .frame(maxWidth: .infinity)
    }

    private func titleRow(_ s: WebPlayer.State?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(s?.title ?? L("Nothing playing", "Nichts läuft")).font(.title2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.75)
                if let s, !s.artist.isEmpty {
                    HStack(spacing: 5) {
                        Text(s.artist).font(.body).lineLimit(1)
                        if findingArtist { ProgressView().controlSize(.mini) }
                        else if !Playback.local { Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).opacity(0.6) }
                    }
                    .foregroundStyle(.white.opacity(0.72))
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                    .onTapGesture { openArtist(s) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(L("Opens the artist", "Öffnet den Künstler"))
                }
            }
            .animation(.smooth(duration: 0.25), value: s?.title)
            Spacer(minLength: 0)
            if let s, !Playback.local { heart(s) }
        }
    }

    /// Tap = favourite, hold = pick a playlist.
    private func heart(_ s: WebPlayer.State) -> some View {
        let liked = s.liked
        func pick() {
            if look.haptics { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
            PlaylistPicker.shared.track = PickTrack(s)
        }
        return Image(systemName: liked == nil ? "plus.circle" : liked == true ? "heart.fill" : "heart")
            .font(.title2)
            .foregroundStyle(liked == true ? tintStyle : AnyShapeStyle(Color.white.opacity(0.85)))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: heartTaps)
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
            .scaleEffect(heartPressed ? 0.8 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.45), value: heartPressed)
            .onTapGesture {
                heartTaps += 1
                if look.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                if liked == nil { Task { await PlaylistPicker.shared.favourite(PickTrack(s), true) } } else { Playback.command("like") }
            }
            .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 20, perform: pick, onPressingChanged: { heartPressed = $0 })
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(L("Favourite", "Favorit"))
            .accessibilityHint(L("Hold to pick a playlist", "Halten, um eine Playlist auszusuchen"))
            .accessibilityAction(named: Text(L("Add to playlist", "Zu Playlist hinzufügen")), pick)
    }

    private func progress(_ s: WebPlayer.State?) -> some View {
        // ticks only while music plays (paused = no wake-ups)
        TimelineView(.animation(minimumInterval: 0.5, paused: !(s?.playing ?? false) || scrub != nil)) { ctx in
            let dur = max(1, s?.durationMs ?? 1)
            let pos = s?.position(at: ctx.date) ?? 0
            let frac = scrub ?? min(1, Double(pos) / Double(dur))
            VStack(spacing: 6) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.22))
                        Capsule().fill(tintStyle).frame(width: max(6, g.size.width * frac))
                            .animation(scrub == nil && s?.playing == true ? .linear(duration: 0.5) : nil, value: frac)   // glides instead of ticking
                    }
                    .frame(height: scrub == nil ? 5 : 9)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in scrub = min(1, max(0, v.location.x / g.size.width)) }
                        .onEnded { _ in
                            if let sc = scrub { Playback.command("seek", Int(sc * Double(dur))) }
                            scrub = nil
                        })
                    .animation(.snappy(duration: 0.2), value: scrub == nil)
                }
                .frame(height: 22)
                HStack {
                    Text(Self.time(Int(frac * Double(dur))))
                    Spacer()
                    Text("-" + Self.time(max(0, dur - Int(frac * Double(dur)))))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.65))
            }
        }
    }

    private func controls(_ s: WebPlayer.State?) -> some View {
        HStack {
            if let sh = s?.shuffle {
                control("shuffle", size: 44, active: sh) { Playback.command("shuffle") }
            } else {
                Spacer().frame(width: 44)
            }
            Spacer()
            control("backward.fill", size: 58) { Playback.command("prev") }
            Spacer()
            control(s?.playing == true ? "pause.fill" : "play.fill", size: 78, primary: true) { Playback.command("toggle") }
            Spacer()
            control("forward.fill", size: 58) { Playback.command("next") }
            Spacer()
            if let rp = s?.repeatMode {
                control(rp == "mixed" ? "repeat.1" : "repeat", size: 44, active: rp != "false") { Playback.command("repeat") }
            } else {
                Spacer().frame(width: 44)
            }
        }
    }

    // MARK: Styling helpers

    private var tintStyle: AnyShapeStyle {
        switch look.playerTint {
        case .white: return AnyShapeStyle(Color.white)
        case .accent: return look.brandStyle
        case .cover:
            if let c = art?.colors {
                return AnyShapeStyle(LinearGradient(colors: c.map { $0.opacity(1) }, startPoint: .leading, endPoint: .trailing))
            }
            return look.brandStyle
        }
    }

    @ViewBuilder
    private func control(_ icon: String, size: CGFloat, primary: Bool = false, active: Bool = false,
                         action: @escaping () -> Void) -> some View {
        let filledPrimary = primary && look.playerButtons == .filled
        Button {
            if look.haptics { UIImpactFeedbackGenerator(style: primary ? .medium : .light).impactOccurred() }
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: size * (primary ? 0.36 : 0.4), weight: .bold))
                .foregroundStyle(filledPrimary ? AnyShapeStyle(Color.black) : (active || primary ? tintStyle : AnyShapeStyle(Color.white.opacity(0.9))))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background {
                    if filledPrimary {
                        Circle().fill(tintStyle)
                    } else if look.playerButtons == .glass && (primary || size >= 58) {
                        Circle().fill(.clear).glass(Circle(), interactive: true, surface: .player)
                    }
                }
                .overlay(alignment: .bottom) {
                    if active { Circle().fill(tintStyle).frame(width: 4, height: 4).offset(y: 2) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(BubbleButtonStyle())
    }

    static func time(_ ms: Int) -> String {
        let s = ms / 1000
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// System volume slider (follows hardware buttons).
private struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = .white
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// AirPlay / Bluetooth output picker.
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = UIColor(Appearance.shared.brandColor)
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
