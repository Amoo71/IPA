import SwiftUI

extension Color {
    static var brand: Color { Appearance.shared.accent.color }
}

extension View {
    @ViewBuilder
    func screenBackground() -> some View {
        if #available(iOS 18.0, *) {
            self.scrollContentBackground(.hidden)
                .background(Color.clear)
                .containerBackground(.clear, for: .navigation)
                .reportsScroll()
        } else {
            self.scrollContentBackground(.hidden)
                .background(Color.clear)
        }
    }

    func clearRow() -> some View {
        listRowBackground(Color.clear)
    }
}

// MARK: - Artwork

struct Artwork: View {
    let url: URL?
    var size: CGFloat? = nil
    var radius: CGFloat = 8
    var circle = false

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .frame(width: size, height: size)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            Rectangle().fill(.white.opacity(0.06))
                            Image(systemName: circle ? "person.fill" : "music.note")
                                .font(.system(size: (size ?? 120) * 0.32))
                                .foregroundStyle(.white.opacity(0.25))
                        }
                    }
                }
            }
            .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)))
    }
}

// MARK: - Rows

struct TrackRow: View {
    let track: STrack
    var index: Int? = nil
    var showArt = true
    @Environment(PlayerStore.self) private var player

    private var isCurrent: Bool { player.track?.uri == track.uri }

    var body: some View {
        HStack(spacing: 12) {
            if showArt {
                Artwork(url: art(track.album?.images, small: true), size: 48, radius: 6)
            } else if let index {
                Group {
                    if isCurrent && player.isPlaying {
                        Image(systemName: "waveform").foregroundStyle(Color.brand)
                    } else {
                        Text("\(index)").foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline.monospacedDigit())
                .frame(width: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).lineLimit(1).foregroundStyle(isCurrent ? Color.brand : .primary)
                HStack(spacing: 4) {
                    if track.explicit == true { Image(systemName: "e.square.fill").font(.caption2) }
                    Text(track.artistLine).lineLimit(1)
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(track.durationMs.mmss).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                player.addToQueue(NowTrack(track: track))
            } label: {
                Label("Zur Warteschlange", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
        }
    }
}

struct MediaRow: View {
    let title: String
    let subtitle: String
    let images: [SImage]?
    var circle = false

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: art(images, small: true), size: 56, radius: 6, circle: circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

struct SectionHeader: View {
    let title: String
    var body: some View { Text(title).font(.title3.weight(.bold)).padding(.horizontal) }
}

// MARK: - Navigation routes

enum Route: Hashable {
    // Audius
    case audiusArtist(String)       // artist ID
    case audiusPlaylist(String)     // playlist ID
    // Local
    case localPlaylist(String)      // playlist ID
    // Spotify (remote / import)
    case liked
    case playlist(SPlaylist)
    case album(id: String, name: String)
    case artist(id: String, name: String)
}

extension View {
    func withRoutes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .audiusArtist(let id): AudiusArtistView(artistID: id)
            case .audiusPlaylist(let id): AudiusPlaylistView(playlistID: id)
            case .localPlaylist(let id): LocalPlaylistView(playlistID: id)
            case .liked: LikedSongsView()
            case .playlist(let p): PlaylistView(playlist: p)
            case .album(let id, let name): AlbumView(id: id, name: name)
            case .artist(let id, let name): ArtistView(id: id, name: name)
            }
        }
    }
}

func plainText(_ s: String?) -> String {
    guard let s, !s.isEmpty else { return "" }
    return s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        .replacingOccurrences(of: "&amp;", with: "&")
        .replacingOccurrences(of: "&#x27;", with: "'")
        .replacingOccurrences(of: "&quot;", with: "\"")
}
