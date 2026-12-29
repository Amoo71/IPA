import SwiftUI

func clock(_ s: Double) -> String {
    guard s.isFinite, s >= 0 else { return "–:––" }
    let n = Int(s)
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
}

/// Glass controls over the page's own video. The video isn't loaded again: the page shows it large underneath.
struct PlayerView: View {
    let tab: Tab
    @State private var shown = true
    @State private var hide: Task<Void, Never>?
    @State private var scrub: Double?
    @State private var drag: CGFloat = 0
    @State private var flash: (String, Bool)?
    @State private var fit = false
    @State private var fast = false
    @State private var gone: Task<Void, Never>?
    private var look: Appearance { .shared }
    private var b: Browser { .shared }

    var body: some View {
        let v = tab.video ?? VideoInfo()
        GeometryReader { geo in
            ZStack {
                gestures(geo.size, v)
                if let flash {
                    Label(flash.0, systemImage: flash.1 ? "goforward" : "gobackward").font(.headline).padding(.horizontal, 18).padding(.vertical, 12).glass(Capsule(), surface: .player)
                        .frame(maxWidth: .infinity, alignment: flash.1 ? .trailing : .leading).padding(.horizontal, 40).transition(.opacity).allowsHitTesting(false)
                }
                if fast { Text("2×  ▸▸").font(.headline).padding(.horizontal, 16).padding(.vertical, 8).glass(Capsule(), surface: .player).frame(maxHeight: .infinity, alignment: .top).padding(.top, 20) }
                if shown || scrub != nil {
                    VStack { top(v); Spacer(); bottom(v) }.padding(.horizontal, 16).padding(.vertical, 10).transition(.opacity)
                    middle(v).transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
        }
        .offset(y: max(0, drag) * 0.35)
        .foregroundStyle(.white)
        .onAppear { arm() }
        .onDisappear { hide?.cancel() }
        .onChange(of: tab.video == nil) { _, none in
            // video gone (next page) → controls close; a short gap between two videos doesn't count
            gone?.cancel()
            if none { gone = Task { try? await Task.sleep(nanoseconds: 2_500_000_000); if !Task.isCancelled, tab.video == nil { b.closePlayer() } } }
        }
    }

    // MARK: Gestures

    private func gestures(_ size: CGSize, _ v: VideoInfo) -> some View {
        Color.black.opacity(shown ? 0.28 : 0.001).ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture(count: 2, coordinateSpace: .local) { p in
                guard look.playerGestures else { return }
                if p.x < size.width * 0.35 { skip(-1) } else if p.x > size.width * 0.65 { skip(1) } else { fit.toggle(); tab.player("fit", fit ? 1 : 0) }
            }
            .onTapGesture { withAnimation(.smooth(duration: 0.2)) { shown.toggle() }; arm() }
            .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 30, perform: { if look.playerGestures, v.playing { fast = true; tick(); tab.player("rate", 2.0) } }, onPressingChanged: { on in if !on, fast { fast = false; tab.player("rate", 1.0) } })
            .simultaneousGesture(DragGesture(minimumDistance: 18)
                .onChanged { d in
                    guard look.playerGestures, !fast else { return }
                    if scrub != nil || (drag == 0 && abs(d.translation.width) > abs(d.translation.height)), v.duration > 0 {
                        if scrub == nil { withAnimation { shown = true } }
                        scrub = min(v.duration, max(0, v.position(d.time) + d.translation.width / size.width * min(180, v.duration)))
                    } else if d.translation.height > 0 { drag = d.translation.height }
                }
                .onEnded { d in
                    if let s = scrub { tab.player("seek", s); scrub = nil; arm() }
                    else if drag > 110 { close() }
                    withAnimation(look.spring) { drag = 0 }
                })
    }

    private func close() { tick(); b.closePlayer() }
    private func skip(_ d: Double) {
        tick()
        tab.player("skip", d * look.skipSeconds)
        withAnimation(.easeOut(duration: 0.12)) { flash = ("\(Int(look.skipSeconds)) s", d > 0) }
        Task { try? await Task.sleep(nanoseconds: 600_000_000); withAnimation { flash = nil } }
        arm()
    }
    private func arm() {
        hide?.cancel()
        hide = Task { try? await Task.sleep(nanoseconds: 3_600_000_000); if !Task.isCancelled, tab.playing, scrub == nil { withAnimation(.smooth(duration: 0.3)) { shown = false } } }
    }

    // MARK: Controls

    private func key(_ i: String, _ s: CGFloat = 44, on: Bool = false, _ f: @escaping () -> Void) -> some View {
        Button { tick(); f(); arm() } label: { Image(systemName: i).font(.system(size: s * 0.4, weight: .semibold)).foregroundStyle(on ? look.brandStyle : AnyShapeStyle(.white)).frame(width: s, height: s).contentShape(Circle()) }
            .buttonStyle(BubbleButtonStyle())
    }

    private func top(_ v: VideoInfo) -> some View {
        GlassContainer {
            HStack(spacing: 10) {
                key("chevron.down") { close() }.glass(Circle(), interactive: true, surface: .player)
                VStack(alignment: .leading, spacing: 1) {
                    Text(v.title.isEmpty ? tab.name : v.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(v.artist.isEmpty ? tab.host : v.artist).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    key("rectangle.inset.bottomright.filled") { b.minimize() }.accessibilityLabel(L("Mini player", "Mini-Player"))
                    if v.canPip { key("pip.enter", on: v.pip) { tab.player("pip", v.pip ? 0 : 1) } }
                    key("airplayvideo") { tab.player("airplay") }
                    more(v)
                }
                .padding(.horizontal, 4).glass(Capsule(), interactive: true, surface: .player)
            }
        }
    }

    private func more(_ v: VideoInfo) -> some View {
        Menu {
            Menu(L("Speed", "Tempo")) { ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3], id: \.self) { r in Button { tab.player("rate", r) } label: { if abs(v.rate - r) < 0.01 { Label("\(r.formatted())×", systemImage: "checkmark") } else { Text("\(r.formatted())×") } } } }
            if !v.tracks.isEmpty {
                Menu(L("Subtitles", "Untertitel")) {
                    Button(L("Off", "Aus")) { tab.player("track", -1) }
                    ForEach(v.tracks) { t in Button { tab.player("track", t.id) } label: { if t.on { Label(t.label, systemImage: "checkmark") } else { Text(t.label) } } }
                }
            }
            Button { tab.player("loop") } label: { Label(L("Repeat", "Wiederholen"), systemImage: v.loop ? "checkmark" : "repeat") }
            Button { fit.toggle(); tab.player("fit", fit ? 1 : 0) } label: { Label(L("Fill screen", "Bild füllen"), systemImage: fit ? "checkmark" : "arrow.up.left.and.arrow.down.right") }
            Button { b.closePlayer(); tab.player("full") } label: { Label(L("iOS player", "iOS-Player"), systemImage: "play.tv") }
        } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44) }
    }

    private func middle(_ v: VideoInfo) -> some View {
        GlassContainer(spacing: 20) {
            HStack(spacing: 26) {
                key("gobackward", 56) { skip(-1) }.glass(Circle(), interactive: true, surface: .player)
                key(v.playing ? "pause.fill" : "play.fill", 76) { tab.player("toggle") }.contentTransition(.symbolEffect(.replace)).glass(Circle(), interactive: true, tint: look.playerAccent ? Color.brand.opacity(0.35) : nil, surface: .player)
                key("goforward", 56) { skip(1) }.glass(Circle(), interactive: true, surface: .player)
            }
        }
    }

    private func bottom(_ v: VideoInfo) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return VStack(spacing: 4) {
            TimelineView(.periodic(from: .now, by: v.playing ? 0.25 : 5)) { c in
                let p = scrub ?? v.position(c.date)
                if v.live { HStack { Circle().fill(.red).frame(width: 8); Text("LIVE").font(.caption.weight(.bold)); Spacer() }.frame(height: 34) }
                else {
                    HStack(spacing: 10) {
                        Text(clock(p)).frame(minWidth: 40, alignment: .leading)
                        Scrubber(value: v.duration > 0 ? p / v.duration : 0, style: look.playerAccent ? look.brandStyle : AnyShapeStyle(.white)) { x, done in
                            scrub = x * v.duration
                            if done { tab.player("seek", x * v.duration); scrub = nil; arm() }
                        }
                        Text("-" + clock(max(0, v.duration - p))).frame(minWidth: 44, alignment: .trailing)
                    }
                    .font(.caption.monospacedDigit().weight(.medium)).frame(height: 34)
                }
            }
            HStack {
                key(v.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", 40) { tab.player("mute") }
                key("repeat", 40, on: v.loop) { tab.player("loop") }
                Spacer()
                if v.height > 0 { Text("\(v.height)p").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.7)) }
                if v.rate != 1 { Text("\(v.rate.formatted())×").font(.caption.weight(.bold)).foregroundStyle(look.brandStyle) }
                Spacer()
                key(fit ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", 40, on: fit) { fit.toggle(); tab.player("fit", fit ? 1 : 0) }
                key("rotate.right", 40) { AppOrientation.turn(landscape: !AppOrientation.landscape) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background { if let f = look.playerFill.style() { shape.fill(f).opacity(0.45) } }
        .glass(shape, surface: .player)
        .frame(maxWidth: 720)
    }
}

struct Scrubber: View {
    let value: Double
    let style: AnyShapeStyle
    let change: (Double, Bool) -> Void
    @State private var on = false
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25)).frame(height: on ? 10 : 6)
                Capsule().fill(style).frame(width: max(0, min(1, value)) * g.size.width, height: on ? 10 : 6)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in if !on { withAnimation(.smooth(duration: 0.15)) { on = true } }; change(min(1, max(0, d.location.x / g.size.width)), false) }
                .onEnded { d in withAnimation(.smooth(duration: 0.15)) { on = false }; change(min(1, max(0, d.location.x / g.size.width)), true) })
        }
    }
}

/// Small floating player: the video of another tab goes on while you browse. Can be dragged into any corner.
struct MiniPlayer: View {
    let tab: Tab
    let area: CGSize
    @State private var corner = UserDefaults.standard.object(forKey: "mini.corner") as? Int ?? 3        // 0 1 / 2 3
    @State private var move: CGSize = .zero
    private var look: Appearance { .shared }
    private var b: Browser { .shared }

    var body: some View {
        let v = tab.video ?? VideoInfo()
        let w = min(look.miniWidth, area.width - 28), h = min(w / max(0.6, v.aspect), area.height * 0.5)
        let shape = RoundedRectangle(cornerRadius: look.miniRadius, style: .continuous)
        ZStack {
            Color.black
            WebHost(tab: tab, touch: false, mini: true)
            Color.clear.contentShape(Rectangle()).onTapGesture { tick(); b.expandMini() }
            VStack {
                HStack { mini("xmark") { b.endMini(restore: true, pause: true) }; Spacer(); mini("arrow.up.left.and.arrow.down.right") { b.expandMini() } }
                Spacer()
                HStack { mini(v.playing ? "pause.fill" : "play.fill") { tab.player("toggle") }; Spacer(); if v.canPip { mini("pip.enter") { tab.player("pip", v.pip ? 0 : 1) } } }
            }
            .padding(6)
            if v.duration > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    GeometryReader { g in Rectangle().fill(look.brandStyle).frame(width: g.size.width * v.position(c.date) / v.duration, height: 3).frame(maxHeight: .infinity, alignment: .bottom) }
                }
                .allowsHitTesting(false)
            }
        }
        .frame(width: w, height: h)
        .clipShape(shape)
        .overlay(shape.stroke(.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
        .offset(move)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: [Alignment.topLeading, .topTrailing, .bottomLeading, .bottomTrailing][min(3, max(0, corner))])
        .padding(.horizontal, 14)
        .padding(.top, look.barStyle.top ? BarView.height + 16 : 8)
        .padding(.bottom, look.barStyle.top ? 12 : BarView.height + 22 + max(0, look.barOffset))
        .gesture(DragGesture(minimumDistance: 6)
            .onChanged { move = $0.translation }
            .onEnded { d in
                let right = corner % 2 == 1, low = corner >= 2, p = d.predictedEndTranslation
                let nr = right ? p.width > -area.width * 0.3 : p.width > area.width * 0.3
                let nl = low ? p.height > -area.height * 0.25 : p.height > area.height * 0.25
                tick()
                withAnimation(look.spring) { corner = (nl ? 2 : 0) + (nr ? 1 : 0); move = .zero }
                UserDefaults.standard.set(corner, forKey: "mini.corner")
            })
    }
    private func mini(_ i: String, _ f: @escaping () -> Void) -> some View {
        Button { tick(); f() } label: { Image(systemName: i).font(.system(size: 13, weight: .bold)).frame(width: 34, height: 34).contentShape(Circle()) }.buttonStyle(BubbleButtonStyle()).glass(Circle(), interactive: true, surface: .player)
    }
}

// MARK: - Game mode

/// Nothing over the game except one faint handle (it opens the controls and moves up and down).
struct GameOverlay: View {
    let tab: Tab
    @State private var open = false
    @State private var fps = 0
    @AppStorage("game.handle") private var y = 0.32
    private var look: Appearance { .shared }
    private var b: Browser { .shared }

    var body: some View {
        @Bindable var look = Appearance.shared
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                if look.gamePad { GamePad().opacity(look.gamePadOpacity) }
                if look.gameFPS, fps > 0 {
                    Text("\(fps) FPS").font(.caption.monospacedDigit().weight(.bold)).padding(.horizontal, 10).padding(.vertical, 5).background(.black.opacity(0.45), in: Capsule())
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 16).padding(.top, 16).allowsHitTesting(false)
                }
                HStack(spacing: 8) {
                    if open {
                        HStack(spacing: 2) {
                            tool("xmark", L("Exit", "Beenden")) { b.setGame(false); SiteStore.shared.edit(tab.url) { $0.game = nil } }
                            tool("rotate.right", L("Rotate", "Drehen")) { AppOrientation.turn(landscape: !AppOrientation.landscape) }
                            tool("gamecontroller.fill", "Pad", on: look.gamePad) { look.gamePad.toggle() }
                            tool("speedometer", "FPS", on: look.gameFPS) { look.gameFPS.toggle() }
                            Menu {
                                ForEach(GameRes.allCases) { r in
                                    Button { SiteStore.shared.edit(tab.url) { $0.res = r }; b.installScripts(); tab.reload() } label: { if (SiteStore.shared.prefs(tab.url).res ?? look.gameRes) == r { Label(r.title, systemImage: "checkmark") } else { Text(r.title) } }
                                }
                            } label: { VStack(spacing: 3) { Image(systemName: "square.resize"); Text(L("Detail", "Schärfe")).font(.system(size: 9, weight: .semibold)) }.frame(width: 50, height: 48) }
                            tool("arrow.clockwise", L("Reload", "Neu")) { tab.reload() }
                        }
                        .padding(.horizontal, 6).glass(RoundedRectangle(cornerRadius: 22, style: .continuous), shadow: true, surface: .player)
                        .transition(.scale(scale: 0.6, anchor: .trailing).combined(with: .opacity))
                    }
                    Capsule().fill(.white.opacity(open ? 0.8 : 0.35)).frame(width: 5, height: 44)
                        .frame(width: 28, height: 76).contentShape(Rectangle())
                        .onTapGesture { tick(); withAnimation(look.spring) { open.toggle() } }
                        .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .named("game"))
                            .onChanged { d in
                                if d.translation.width < -24, abs(d.translation.width) > abs(d.translation.height) { if !open { withAnimation(look.spring) { open = true } } }
                                else { y = min(0.85, max(0.05, d.location.y / max(1, geo.size.height))) }
                            })
                        .accessibilityLabel(L("Game menu", "Spiele-Menü")).accessibilityAddTraits(.isButton)
                }
                .offset(y: geo.size.height * y - 38)
            }
        }
        .coordinateSpace(name: "game")
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .task(id: look.gameFPS) {
            guard look.gameFPS else { return }
            let s = "(function(){var w=window;if(!w.__fps){w.__fps={n:0,t:performance.now()};(function r(){w.__fps.n++;requestAnimationFrame(r)})()}var f=w.__fps,t=performance.now(),v=f.n*1000/Math.max(1,t-f.t);f.n=0;f.t=t;return Math.round(v)})()"
            while !Task.isCancelled {
                if let wv = tab.web { fps = ((try? await wv.evaluateJavaScript(s, in: tab.gameFrame, contentWorld: PageScripts.world)) as? NSNumber)?.intValue ?? 0 }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func tool(_ i: String, _ t: String, on: Bool = false, _ f: @escaping () -> Void) -> some View {
        Button { tick(); f() } label: { VStack(spacing: 3) { Image(systemName: i).foregroundStyle(on ? look.brandStyle : AnyShapeStyle(.white)); Text(t).font(.system(size: 9, weight: .semibold)).lineLimit(1) }.frame(width: 50, height: 48).contentShape(Rectangle()) }.buttonStyle(BubbleButtonStyle())
    }
}

/// Keyboard games on a touch screen: stick = WASD + arrow keys, buttons = usual keys.
struct GamePad: View {
    @State private var held: Set<String> = []
    @State private var stick: CGSize = .zero

    var body: some View {
        HStack(alignment: .bottom) {
            ZStack {
                Circle().fill(.white.opacity(0.10)).overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1.5))
                Circle().fill(.white.opacity(0.45)).frame(width: 54, height: 54).offset(stick)
            }
            .frame(width: 134, height: 134).contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    let x = d.location.x - 67, y = d.location.y - 67, l = max(1, hypot(x, y)), k = min(1, 44 / l)
                    stick = CGSize(width: x * k, height: y * k)
                    var n = Set<String>()
                    if l > 16 {
                        if x / l < -0.38 { n.formUnion(["KeyA", "ArrowLeft"]) }
                        if x / l > 0.38 { n.formUnion(["KeyD", "ArrowRight"]) }
                        if y / l < -0.38 { n.formUnion(["KeyW", "ArrowUp"]) }
                        if y / l > 0.38 { n.formUnion(["KeyS", "ArrowDown"]) }
                    }
                    set(n)
                }
                .onEnded { _ in stick = .zero; set([]) })
            Spacer(minLength: 20).allowsHitTesting(false)
            VStack(spacing: 10) {
                HStack(spacing: 10) { PadKey(t: "Q", code: "KeyQ"); PadKey(t: "E", code: "KeyE"); PadKey(t: "R", code: "KeyR") }
                HStack(spacing: 10) { PadKey(t: "⇧", code: "ShiftLeft"); PadKey(t: "↵", code: "Enter"); PadKey(t: "␣", code: "Space", size: 70) }
            }
        }
        .padding(.horizontal, 34).padding(.bottom, 38)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .onDisappear { set([]) }
    }
    private func set(_ n: Set<String>) {
        for k in held.subtracting(n) { Browser.shared.key(k, false) }
        for k in n.subtracting(held) { Browser.shared.key(k, true) }
        held = n
    }
}
private struct PadKey: View {
    let t: String
    let code: String
    var size: CGFloat = 52
    @State private var down = false
    var body: some View {
        Text(t).font(.title3.weight(.bold)).frame(width: size, height: size)
            .background(.white.opacity(down ? 0.45 : 0.12), in: Circle()).overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1.5)).contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; Browser.shared.key(code, true) } }
                .onEnded { _ in down = false; Browser.shared.key(code, false) })
            .onDisappear { if down { Browser.shared.key(code, false) } }
    }
}
