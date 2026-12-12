import SwiftUI

// MARK: - Shared header

struct DetailHeader: View {
    let imageURL: URL?
    let title: String
    let subtitle: String
    var circle = false

    var body: some View {
        VStack(spacing: 12) {
            Artwork(url: imageURL, size: 180, radius: circle ? 90 : 12, circle: circle)
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}

// MARK: - Audius Artist

struct AudiusArtistView: View {
    let artistID: String
    @Environment(PlayerStore.self) private var player
    @State private var artist: AUser?
    @State private var tracks: [ATrack] = []

    var body: some View {
        ScrollView {
            if let artist {
                DetailHeader(
                    imageURL: artist.profilePicture?.large,
                    title: artist.name,
                    subtitle: "\(artist.followerCount ?? 0) Follower · \(artist.trackCount ?? 0) Songs",
                    circle: true
                )

                if !tracks.isEmpty {
                    Button {
                        player.play(tracks: tracks.map { $0.toNowTrack() })
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.title2).foregroundStyle(.black)
                            .frame(width: 56, height: 56)
                            .background(Color.brand, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 8)

                    ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                        AudiusTrackRow(track: track) {
                            player.play(tracks: tracks.map { $0.toNowTrack() }, at: i)
                        }
                    }
                    .padding(.horizontal)
                }

                // Credit
                Text("Musik von Audius · Künstler: \(artist.name)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding()
            } else {
                ProgressView().padding(.top, 60)
            }
            Spacer(minLength: 120)
        }
        .screenBackground()
        .task {
            artist = try? await AudiusAPI.shared.user(id: artistID)
            tracks = (try? await AudiusAPI.shared.userTracks(id: artistID)) ?? []
        }
    }
}

// MARK: - Audius Playlist

struct AudiusPlaylistView: View {
    let playlistID: String
    @Environment(PlayerStore.self) private var player
    @State private var tracks: [ATrack] = []
    @State private var title = ""

    var body: some View {
        ScrollView {
            if !tracks.isEmpty {
                Text(title).font(.title2.bold()).padding()

                Button {
                    player.play(tracks: tracks.map { $0.toNowTrack() })
                } label: {
                    Image(systemName: "play.fill")
                        .font(.title2).foregroundStyle(.black)
                        .frame(width: 56, height: 56)
                        .background(Color.brand, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 8)

                ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                    AudiusTrackRow(track: track) {
                        player.play(tracks: tracks.map { $0.toNowTrack() }, at: i)
                    }
                }
                .padding(.horizontal)

                Text("Musik von Audius")
                    .font(.caption2).foregroundStyle(.tertiary).padding()
            } else {
                ProgressView().padding(.top, 60)
            }
            Spacer(minLength: 120)
        }
        .screenBackground()
        .task {
            tracks = (try? await AudiusAPI.shared.playlistTracks(id: playlistID)) ?? []
        }
    }
}

// MARK: - Local Playlist

struct LocalPlaylistView: View {
    let playlistID: String
    @Environment(PlayerStore.self) private var player

    var body: some View {
        let playlist = LocalFileManager.shared.playlists.first { $0.id == playlistID }
        let tracks = playlist.map { LocalFileManager.shared.tracksFor(playlist: $0) } ?? []

        ScrollView {
            if let playlist {
                Text(playlist.name).font(.title2.bold()).padding()

                if !tracks.isEmpty {
                    Button {
                        player.play(tracks: tracks.map { $0.toNowTrack() })
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.title2).foregroundStyle(.black)
                            .frame(width: 56, height: 56)
                            .background(Color.brand, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 8)

                    ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                        Button {
                            player.play(tracks: tracks.map { $0.toNowTrack() }, at: i)
                        } label: {
                            HStack(spacing: 12) {
                                Text("\(i + 1)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title).font(.subheadline).lineLimit(1)
                                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(track.durationMs.mmss).font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal)
                }
            } else {
                Text("Playlist nicht gefunden").foregroundStyle(.secondary).padding(.top, 60)
            }
            Spacer(minLength: 120)
        }
        .screenBackground()
    }
}

// MARK: - Spotify views (kept for remote mode / import)

struct LikedSongsView: View {
    var body: some View {
        Text("Lieblingssongs (Spotify Remote)").screenBackground()
    }
}

struct PlaylistView: View {
    let playlist: SPlaylist
    var body: some View {
        Text(playlist.name).screenBackground()
    }
}

struct AlbumView: View {
    let id: String; let name: String
    var body: some View {
        Text(name).screenBackground()
    }
}

struct ArtistView: View {
    let id: String; let name: String
    var body: some View {
        Text(name).screenBackground()
    }
}
