import SwiftUI

/// Routes pushed inside Audio (also reachable from channel hubs).
enum AudioRoute: Hashable {
    case equalizer
    case jellyfinAlbum(JellyfinItem)
    case jellyfinArtist(JellyfinItem)
    case jellyfinArtistID(String)
    case jellyfinPlaylist(JellyfinItem)
    case jellyfinSongs(JellyfinSongList)
}

struct AudioDestination: View {
    var route: AudioRoute

    var body: some View {
        switch route {
        case .equalizer: EqualizerView()
        case .jellyfinAlbum(let album): JellyfinAlbumView(album: album)
        case .jellyfinArtist(let artist): JellyfinArtistView(artist: artist)
        case .jellyfinArtistID(let id): JellyfinArtistLoader(id: id)
        case .jellyfinPlaylist(let playlist): JellyfinPlaylistView(playlist: playlist)
        case .jellyfinSongs(let list): JellyfinSongsView(list: list)
        }
    }
}
