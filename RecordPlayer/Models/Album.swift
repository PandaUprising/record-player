import Foundation

struct PlayerTrack: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let artworkURL: URL?
    let artworkIdentifier: String?
    let artworkData: Data?
    let artworkColours: [ArtworkColour]
    let palette: ArtworkPalette

    init(
        id: String = UUID().uuidString,
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        artworkURL: URL? = nil,
        artworkIdentifier: String? = nil,
        artworkData: Data? = nil,
        artworkColours: [ArtworkColour] = [],
        palette: ArtworkPalette = .sunset
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artworkURL = artworkURL
        self.artworkIdentifier = artworkIdentifier
        self.artworkData = artworkData
        self.artworkColours = artworkColours
        self.palette = palette
    }
}

struct SpotifyPlaylist: Identifiable, Equatable, Sendable, Decodable {
    let id: String
    let name: String
    let ownerName: String
    let ownerID: String
    let artworkURL: URL?
    let spotifyURI: String
    let itemCount: Int
    let isCollaborative: Bool
    let isPublic: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, owner, images, uri, items, tracks, collaborative
        case isPublic = "public"
    }

    private struct Owner: Decodable { let displayName: String?; let id: String }
    private struct Image: Decodable { let url: URL }
    private struct Items: Decodable { let total: Int }

    init(
        id: String,
        name: String,
        ownerName: String,
        ownerID: String? = nil,
        artworkURL: URL?,
        spotifyURI: String,
        itemCount: Int,
        isCollaborative: Bool = false,
        isPublic: Bool? = true
    ) {
        self.id = id
        self.name = name
        self.ownerName = ownerName
        self.ownerID = ownerID ?? ownerName
        self.artworkURL = artworkURL
        self.spotifyURI = spotifyURI
        self.itemCount = itemCount
        self.isCollaborative = isCollaborative
        self.isPublic = isPublic
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let owner = try container.decode(Owner.self, forKey: .owner)
        let images = try container.decodeIfPresent([Image].self, forKey: .images) ?? []
        let items = try container.decodeIfPresent(Items.self, forKey: .items)
            ?? container.decode(Items.self, forKey: .tracks)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        ownerName = owner.displayName ?? owner.id
        ownerID = owner.id
        artworkURL = images.first?.url
        spotifyURI = try container.decode(String.self, forKey: .uri)
        itemCount = items.total
        isCollaborative = try container.decode(Bool.self, forKey: .collaborative)
        isPublic = try container.decodeIfPresent(Bool.self, forKey: .isPublic)
    }
}

struct SpotifyAlbum: Identifiable, Equatable, Sendable, Decodable {
    let id: String
    let name: String
    let artistName: String
    let artworkURL: URL?
    let spotifyURI: String
    let itemCount: Int

    private enum CodingKeys: String, CodingKey { case id, name, artists, images, uri, totalTracks }
    private struct Artist: Decodable { let name: String }
    private struct Image: Decodable { let url: URL }

    init(id: String, name: String, artistName: String, artworkURL: URL?, spotifyURI: String, itemCount: Int) {
        self.id = id
        self.name = name
        self.artistName = artistName
        self.artworkURL = artworkURL
        self.spotifyURI = spotifyURI
        self.itemCount = itemCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let artists = try container.decode([Artist].self, forKey: .artists)
        let images = try container.decodeIfPresent([Image].self, forKey: .images) ?? []
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        artistName = artists.map(\.name).joined(separator: ", ")
        artworkURL = images.first?.url
        spotifyURI = try container.decode(String.self, forKey: .uri)
        itemCount = try container.decode(Int.self, forKey: .totalTracks)
    }
}

enum LibraryItemKind: String, Codable, Sendable { case playlist, album, likedSongs }

struct LibraryItem: Identifiable, Equatable, Hashable, Codable, Sendable {
    let id: String
    let kind: LibraryItemKind
    let title: String
    let subtitle: String
    let artworkURL: URL?
    let spotifyURI: String
    let itemCount: Int
    let isCollaborative: Bool
    let isPublic: Bool?

    init(
        id: String,
        kind: LibraryItemKind,
        title: String,
        subtitle: String,
        artworkURL: URL?,
        spotifyURI: String,
        itemCount: Int,
        isCollaborative: Bool = false,
        isPublic: Bool? = true
    ) {
        self.id = "\(kind.rawValue):\(id)"
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL
        self.spotifyURI = spotifyURI
        self.itemCount = itemCount
        self.isCollaborative = isCollaborative
        self.isPublic = isPublic
    }

    init(playlist: SpotifyPlaylist) {
        self.init(
            id: playlist.id,
            kind: .playlist,
            title: playlist.name,
            subtitle: playlist.ownerName,
            artworkURL: playlist.artworkURL,
            spotifyURI: playlist.spotifyURI,
            itemCount: playlist.itemCount,
            isCollaborative: playlist.isCollaborative,
            isPublic: playlist.isPublic
        )
    }

    init(album: SpotifyAlbum) {
        self.init(
            id: album.id,
            kind: .album,
            title: album.name,
            subtitle: album.artistName,
            artworkURL: album.artworkURL,
            spotifyURI: album.spotifyURI,
            itemCount: album.itemCount
        )
    }

    static func likedSongs(count: Int, userID: String = "demo") -> LibraryItem {
        LibraryItem(
            id: "saved-tracks",
            kind: .likedSongs,
            title: "Liked Songs",
            subtitle: "Your saved tracks",
            artworkURL: nil,
            spotifyURI: "spotify:user:\(userID):collection",
            itemCount: count,
            isPublic: false
        )
    }
}

enum LibrarySection: String, CaseIterable, Identifiable, Codable, Sendable {
    case playlists, albums, likedSongs
    var id: Self { self }
    var title: String {
        switch self {
        case .playlists: "Playlists"
        case .albums: "Albums"
        case .likedSongs: "Liked Songs"
        }
    }
}

enum RepeatMode: String, CaseIterable, Codable, Sendable {
    case off, context, track
    var next: RepeatMode {
        switch self {
        case .off: .context
        case .context: .track
        case .track: .off
        }
    }
    var title: String {
        switch self {
        case .off: "Repeat Off"
        case .context: "Repeat All"
        case .track: "Repeat One"
        }
    }
    var symbol: String { self == .track ? "repeat.1" : "repeat" }
}

struct QueueTrack: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let artworkURL: URL?
    let spotifyURI: String
    let duration: TimeInterval
}

enum ConnectionTransport: String, Equatable, Sendable {
    case demo = "Simulator Demo"
    case appRemote = "Spotify App Remote"
    case webSync = "Spotify Web Sync"
    case reconnecting = "Reconnecting"
    case offline = "Offline"
}

struct ArtworkColour: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
}

enum ArtworkPalette: String, CaseIterable, Equatable, Sendable {
    case sunset
    case ocean
    case violet
}

enum VinylStyle: String, CaseIterable, Identifiable, Sendable {
    case classic
    case translucent
    case marbled
    case splatter

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum VinylColourChoice: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case smoke
    case ruby
    case amber
    case cobalt
    case violet

    var id: Self { self }
    var title: String { self == .automatic ? "Auto" : rawValue.capitalized }
}

enum AppTab: Hashable, Sendable { case library, turntable, settings }
enum PlaybackPhase: Equatable, Sendable { case ready, pendingCrackle, playing, paused }

enum ConnectionState: Equatable, Sendable {
    case demo, disconnected, connecting, connected, needsAuthorization
    case failed(String)
}

struct PlaybackSnapshot: Equatable, Sendable {
    let track: PlayerTrack
    let isPlaying: Bool
    let elapsedTime: TimeInterval
    let shuffleEnabled: Bool
    let contextURI: String?
    let contextName: String?
    let repeatMode: RepeatMode

    init(
        track: PlayerTrack,
        isPlaying: Bool,
        elapsedTime: TimeInterval,
        shuffleEnabled: Bool,
        contextURI: String? = nil,
        contextName: String? = nil,
        repeatMode: RepeatMode = .off
    ) {
        self.track = track
        self.isPlaying = isPlaying
        self.elapsedTime = elapsedTime
        self.shuffleEnabled = shuffleEnabled
        self.contextURI = contextURI
        self.contextName = contextName
        self.repeatMode = repeatMode
    }
}

enum DemoCatalog {
    static let tracks: [PlayerTrack] = [
        PlayerTrack(title: "Afterglow", artist: "The Night Lines", album: "Last Light", duration: 271, palette: .sunset),
        PlayerTrack(title: "Blue Hours", artist: "Mara Vale", album: "Low Tide", duration: 245, palette: .ocean),
        PlayerTrack(title: "Half Awake", artist: "Common Places", album: "Mirage", duration: 232, palette: .violet)
    ]

    static let playlists: [SpotifyPlaylist] = [
        SpotifyPlaylist(id: "demo-night", name: "Night Drive", ownerName: "Zachery", artworkURL: nil, spotifyURI: "spotify:playlist:demo-night", itemCount: 32),
        SpotifyPlaylist(id: "demo-sunday", name: "Slow Sunday", ownerName: "Zachery", artworkURL: nil, spotifyURI: "spotify:playlist:demo-sunday", itemCount: 18, isPublic: false),
        SpotifyPlaylist(id: "demo-friends", name: "Friends on Aux", ownerName: "The Crew", artworkURL: nil, spotifyURI: "spotify:playlist:demo-friends", itemCount: 47, isCollaborative: true),
        SpotifyPlaylist(id: "demo-discoveries", name: "New Discoveries", ownerName: "Record Player", artworkURL: nil, spotifyURI: "spotify:playlist:demo-discoveries", itemCount: 25)
    ]

    static let albums: [SpotifyAlbum] = [
        SpotifyAlbum(id: "demo-album-light", name: "Last Light", artistName: "The Night Lines", artworkURL: nil, spotifyURI: "spotify:album:demo-light", itemCount: 11),
        SpotifyAlbum(id: "demo-album-tide", name: "Low Tide", artistName: "Mara Vale", artworkURL: nil, spotifyURI: "spotify:album:demo-tide", itemCount: 9),
        SpotifyAlbum(id: "demo-album-mirage", name: "Mirage", artistName: "Common Places", artworkURL: nil, spotifyURI: "spotify:album:demo-mirage", itemCount: 12)
    ]
}
