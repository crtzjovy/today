import Foundation

extension String {
    var trimmed: String { return trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct Track: Identifiable, Codable, Hashable {
    var id: Int
    var title: String
    var artist: String
    var album: String = ""
    var genre: String = ""
    var category: String = ""
    var durationSec: Int = 0
    var fileName: String = ""
    var mediaID: String = ""
    var remoteURL: String = ""
    var isVideo: Bool = false
    var playCount: Int = 0
    var addedOn: Date = Date()
    var lyrics: String = ""
    var lyricsTried: Bool = false
}

struct Account: Identifiable, Codable, Hashable {
    var id: Int
    var username: String
    var fullName: String
    var salt: String
    var hash: String
    var isAdmin: Bool
    var createdAt: Date
    var lastLogin: Date?
}

struct FavoriteRow: Codable, Hashable {
    var userID: Int
    var trackID: Int
}

struct Playlist: Identifiable, Codable, Hashable {
    var id: Int
    var userID: Int
    var name: String
    var trackIDs: [Int] = []
}

struct FollowRow: Codable, Hashable {
    var userID: Int
    var artist: String
}

struct UsageSession: Identifiable, Codable, Hashable {
    var id: UUID
    var userID: Int
    var start: Date
    var end: Date
}

struct ListenItem: Identifiable, Codable, Hashable {
    var id: Int
    var userID: Int
    var created: Date
    var clipFile: String
    var status: String = "pending"
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var link: String = ""
    var message: String = ""
}

struct AppData: Codable {
    var tracks: [Track] = []
    var accounts: [Account] = []
    var favorites: [FavoriteRow] = []
    var playlists: [Playlist] = []
    var follows: [FollowRow] = []
    var sessions: [UsageSession] = []
    var clips: [ListenItem] = []
    var nextTrackID: Int = 1
    var nextPlaylistID: Int = 1
    var nextAccountID: Int = 1
    var nextClipID: Int = 1
}

enum LibKind: Hashable {
    case all, fav, top, recent
    case playlist(Int)
    case artist(String)
    case genre(String)
}

struct NameCount: Identifiable, Hashable {
    let name: String
    let count: Int
    var id: String { return name }
}
