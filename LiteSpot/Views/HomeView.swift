import SwiftUI

struct HomeView: View {
    @Environment(PlayerStore.self) private var player
    @State private var trending: [ATrack] = []
    @State private var underground: [ATrack] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {

                // Quick actions
                HStack(spacing: 12) {
                    QuickTile(icon: "music.note.list", title: "Dateien", color: .blue) {}
                    QuickTile(icon: "flame.fill", title: "Trending", color: .orange) {
                        if !trending.isEmpty {
                            player.play(tracks: trending.map { $0.toNowTrack() })
                        }
                    }
                }
                .padding(.horizontal)

                // Local files
                if !LocalFileManager.shared.tracks.isEmpty {
                    sectionHeader("Deine Musik")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(LocalFileManager.shared.tracks.prefix(10)) { track in
                                localTrackCard(track)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                // Trending
                if !trending.isEmpty {
                    sectionHeader("Trending auf Audius")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(trending.prefix(15)) { track in
                                audiusTrackCard(track)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                // Underground
                if !underground.isEmpty {
                    sectionHeader("Underground")
                    ForEach(underground.prefix(10)) { track in
                        AudiusTrackRow(track: track) {
                            player.play(tracks: underground.map { $0.toNowTrack() },
                                       at: underground.firstIndex(of: track) ?? 0)
                        }
                    }
                    .padding(.horizontal)
                }

                Spacer(minLength: 120)
            }
            .padding(.top, 8)
            .screenBackground()
        }
        .task {
            guard !loaded else { return }
            loaded = true
            async let t = AudiusAPI.shared.trending()
            async let u = AudiusAPI.shared.trending(time: "allTime")
            trending = (try? await t) ?? []
            underground = Array((try? await u) ?? []).suffix(20)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .padding(.horizontal)
    }

    private func audiusTrackCard(_ track: ATrack) -> some View {
        Button {
            player.play(tracks: trending.map { $0.toNowTrack() },
                       at: trending.firstIndex(of: track) ?? 0)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                AsyncImage(url: track.artwork?.medium) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 10).fill(.ultraThinMaterial)
                }
                .frame(width: 140, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Text(track.title).font(.caption.bold()).lineLimit(1)
                Text(track.user.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 140)
        }
        .buttonStyle(.plain)
    }

    private func localTrackCard(_ track: LocalTrack) -> some View {
        Button {
            let all = LocalFileManager.shared.tracks.map { $0.toNowTrack() }
            let idx = LocalFileManager.shared.tracks.firstIndex(of: track) ?? 0
            player.play(tracks: all, at: idx)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let url = LocalFileManager.shared.artworkURL(for: track),
                       let data = try? Data(contentsOf: url),
                       let img = UIImage(data: data) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 10).fill(.ultraThinMaterial)
                            .overlay(Image(systemName: "music.note").font(.title).foregroundStyle(.secondary))
                    }
                }
                .frame(width: 140, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Text(track.title).font(.caption.bold()).lineLimit(1)
                Text(track.artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 140)
        }
        .buttonStyle(.plain)
    }
}

struct QuickTile: View {
    let icon: String
    let title: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title).font(.subheadline.bold())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct AudiusTrackRow: View {
    let track: ATrack
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AsyncImage(url: track.artwork?.small) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 6).fill(.ultraThinMaterial)
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.subheadline).lineLimit(1)
                    Text(track.user.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(track.durationMs.mmss).font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }
}
