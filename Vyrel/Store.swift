import Foundation
import CryptoKit
import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published private(set) var data = AppData()
    @Published private(set) var currentUser: Account?
    @Published var showWelcome = false
    @Published var previousLogin: Date?

    private var book: ArtistBook?
    private var displayCache: [Int: String] = [:]
    private var sessionID: UUID?

    static let supportURL: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Vyrel", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    static let libraryURL: URL = {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Vyrel Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    private var dataURL: URL { return Store.supportURL.appendingPathComponent("data.json") }

    init() {
        load()
        let saved = UserDefaults.standard.integer(forKey: "vyrel.userID")
        if saved > 0, let a = data.accounts.first(where: { $0.id == saved }) {
            currentUser = a
            startSession()
        }
        repairNames()
    }

    private func load() {
        guard let d = try? Data(contentsOf: dataURL) else { return }
        if let v = try? JSONDecoder().decode(AppData.self, from: d) { data = v }
    }

    private func save() {
        do {
            let d = try JSONEncoder().encode(data)
            try d.write(to: dataURL, options: .atomic)
        } catch {
            print("Vyrel: could not save: \(error)")
        }
    }

    private func mutate(tracksChanged: Bool = false, _ f: (inout AppData) -> Void) {
        f(&data)
        if tracksChanged { book = nil; displayCache = [:] }
        save()
    }

    // ---------- accounts ----------
    static func hash(_ password: String, _ salt: String) -> String {
        var d = Data((salt + password).utf8)
        for _ in 0..<5000 { d = Data(SHA256.hash(data: d)) }
        return d.map { String(format: "%02x", $0) }.joined()
    }

    var isAdmin: Bool { return currentUser?.isAdmin ?? false }
    var userCount: Int { return data.accounts.count }
    private var uid: Int { return currentUser?.id ?? -1 }

    func register(username: String, fullName: String, password: String) -> String {
        let u = username.trimmed
        if u.count < 3 || u.count > 50 { return "Username must be 3 to 50 characters." }
        if !Rx.matches(u, "^[A-Za-z0-9_.-]+$", options: []) { return "Username may use letters, numbers, . _ - only." }
        if password.count < 4 { return "Password must be at least 4 characters." }
        if data.accounts.contains(where: { $0.username.lowercased() == u.lowercased() }) { return "That username is taken." }
        let salt = UUID().uuidString
        let acc = Account(id: data.nextAccountID, username: u, fullName: fullName.trimmed, salt: salt,
                          hash: Store.hash(password, salt), isAdmin: data.accounts.isEmpty, createdAt: Date(), lastLogin: nil)
        mutate { $0.accounts.append(acc); $0.nextAccountID += 1 }
        return ""
    }

    func signIn(username: String, password: String) -> Bool {
        let u = username.trimmed.lowercased()
        guard let i = data.accounts.firstIndex(where: { $0.username.lowercased() == u }) else { return false }
        let a = data.accounts[i]
        if Store.hash(password, a.salt) != a.hash { return false }
        previousLogin = a.lastLogin
        mutate { $0.accounts[i].lastLogin = Date() }
        currentUser = data.accounts[i]
        UserDefaults.standard.set(a.id, forKey: "vyrel.userID")
        startSession()
        showWelcome = true
        return true
    }

    func signOut() {
        touchSession()
        sessionID = nil
        currentUser = nil
        showWelcome = false
        UserDefaults.standard.removeObject(forKey: "vyrel.userID")
    }

    // ---------- time spent ----------
    private func startSession() {
        guard currentUser != nil else { return }
        let s = UsageSession(id: UUID(), userID: uid, start: Date(), end: Date())
        sessionID = s.id
        mutate { $0.sessions.append(s) }
    }

    func touchSession() {
        guard currentUser != nil else { return }
        guard let sid = sessionID, let i = data.sessions.firstIndex(where: { $0.id == sid }) else { startSession(); return }
        mutate { $0.sessions[i].end = Date() }
    }

    func usageMinutes(days: Int) -> [Int] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var res = [Int](repeating: 0, count: days)
        for s in data.sessions where s.userID == uid {
            let day = cal.startOfDay(for: s.start)
            let diff = cal.dateComponents([.day], from: day, to: today).day ?? 999
            if diff >= 0 && diff < days {
                res[days - 1 - diff] += Int((s.end.timeIntervalSince(s.start) / 60).rounded())
            }
        }
        return res
    }

    func usageTotalMinutes() -> Int {
        var sec: Double = 0
        for s in data.sessions where s.userID == uid { sec += s.end.timeIntervalSince(s.start) }
        return Int((sec / 60).rounded())
    }

    func userStats() -> (songs: Int, playlists: Int, favorites: Int) {
        return (data.tracks.count, playlists.count, data.favorites.filter { $0.userID == uid }.count)
    }

    // ---------- reading ----------
    private func artistBook() -> ArtistBook {
        if let b = book { return b }
        let b = ArtistBook(tracks: data.tracks)
        book = b
        displayCache = [:]
        return b
    }

    func displayArtist(_ t: Track) -> String {
        if t.id > 0, let c = displayCache[t.id] { return c }
        let r = artistBook().displayArtist(t)
        if t.id > 0 { displayCache[t.id] = r }
        return r
    }

    func primaryArtist(_ t: Track) -> String {
        let l = artistBook().creditsAll(artist: t.artist, title: t.title)
        if let f = l.first, !f.isEmpty { return f }
        return t.artist
    }

    var favoriteIDs: Set<Int> { return Set(data.favorites.filter { $0.userID == uid }.map { $0.trackID }) }
    var playlists: [Playlist] { return data.playlists.filter { $0.userID == uid } }

    func track(id: Int) -> Track? { return data.tracks.first(where: { $0.id == id }) }

    func tracks(for kind: LibKind, search: String = "") -> [Track] {
        var list = data.tracks
        switch kind {
        case .all, .top, .recent:
            break
        case .fav:
            let f = favoriteIDs
            list = list.filter { f.contains($0.id) }
        case .playlist(let pid):
            if let pl = playlists.first(where: { $0.id == pid }) {
                let byID = Dictionary(data.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                list = pl.trackIDs.compactMap { byID[$0] }
            } else {
                list = []
            }
        case .artist(let name):
            let b = artistBook()
            let want = ArtistBook.norm(name)
            list = list.filter { t in b.pageArtists(artist: t.artist, title: t.title).contains(where: { ArtistBook.norm($0) == want }) }
        case .genre(let g):
            list = list.filter { $0.category == g }
        }

        let words = search.replacingOccurrences(of: "_", with: " ").lowercased()
            .split(separator: " ").map { String($0) }.filter { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-")) != "" }
        if !words.isEmpty {
            list = list.filter { t in
                let hay = [t.title, t.artist, t.album, t.genre].map { $0.replacingOccurrences(of: "_", with: " ").lowercased() }
                return words.allSatisfy { w in hay.contains(where: { $0.contains(w) }) }
            }
        }

        switch kind {
        case .top:
            list.sort { $0.playCount != $1.playCount ? $0.playCount > $1.playCount : $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .recent:
            list.sort { $0.addedOn != $1.addedOn ? $0.addedOn > $1.addedOn : $0.id > $1.id }
        case .playlist:
            break
        case .artist, .genre:
            list.sort { $0.playCount != $1.playCount ? $0.playCount > $1.playCount : $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        default:
            list.sort {
                let a = $0.artist.localizedCaseInsensitiveCompare($1.artist)
                if a != .orderedSame { return a == .orderedAscending }
                let b = $0.album.localizedCaseInsensitiveCompare($1.album)
                if b != .orderedSame { return b == .orderedAscending }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
        return list
    }

    func artists() -> [NameCount] {
        let b = artistBook()
        var counts: [String: Int] = [:]
        var disp: [String: String] = [:]
        for t in data.tracks {
            for a in b.pageArtists(artist: t.artist, title: t.title) {
                var key = ArtistBook.norm(a)
                if key.isEmpty { key = a.lowercased() }
                counts[key, default: 0] += 1
                if disp[key] == nil { disp[key] = a }
            }
        }
        let keys = counts.keys.sorted { (disp[$0] ?? "").localizedCaseInsensitiveCompare(disp[$1] ?? "") == .orderedAscending }
        return keys.map { NameCount(name: disp[$0] ?? $0, count: counts[$0] ?? 0) }
    }

    func genres() -> [NameCount] {
        var counts: [String: Int] = [:]
        for t in data.tracks where !t.category.isEmpty { counts[t.category, default: 0] += 1 }
        let l = counts.map { NameCount(name: $0.key, count: $0.value) }
        return l.sorted {
            if ($0.name == "Other") != ($1.name == "Other") { return $1.name == "Other" }
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.name < $1.name
        }
    }

    // ---------- favourites, playlists, following ----------
    func isFav(_ id: Int) -> Bool { return data.favorites.contains(where: { $0.userID == uid && $0.trackID == id }) }

    func setFav(_ id: Int, _ on: Bool) {
        let u = uid
        mutate { d in
            d.favorites.removeAll { $0.userID == u && $0.trackID == id }
            if on { d.favorites.append(FavoriteRow(userID: u, trackID: id)) }
        }
        objectWillChange.send()
    }

    @discardableResult
    func createPlaylist(_ name: String) -> Int {
        let n = name.trimmed
        let id = data.nextPlaylistID
        let p = Playlist(id: id, userID: uid, name: n.isEmpty ? "New playlist" : n, trackIDs: [])
        mutate { $0.playlists.append(p); $0.nextPlaylistID += 1 }
        return id
    }

    func renamePlaylist(_ id: Int, _ name: String) {
        guard let i = data.playlists.firstIndex(where: { $0.id == id && $0.userID == uid }) else { return }
        mutate { $0.playlists[i].name = name.trimmed }
    }

    func deletePlaylist(_ id: Int) {
        let u = uid
        mutate { $0.playlists.removeAll { $0.id == id && $0.userID == u } }
    }

    func addToPlaylist(_ pid: Int, _ trackID: Int) {
        guard let i = data.playlists.firstIndex(where: { $0.id == pid && $0.userID == uid }) else { return }
        if data.playlists[i].trackIDs.contains(trackID) { return }
        mutate { $0.playlists[i].trackIDs.append(trackID) }
    }

    func removeFromPlaylist(_ pid: Int, _ trackID: Int) {
        guard let i = data.playlists.firstIndex(where: { $0.id == pid && $0.userID == uid }) else { return }
        mutate { $0.playlists[i].trackIDs.removeAll { $0 == trackID } }
    }

    func isFollowing(_ artist: String) -> Bool {
        let k = ArtistBook.norm(artist)
        return data.follows.contains(where: { $0.userID == uid && ArtistBook.norm($0.artist) == k })
    }

    func setFollowing(_ artist: String, _ on: Bool) {
        let u = uid
        let k = ArtistBook.norm(artist)
        mutate { d in
            d.follows.removeAll { $0.userID == u && ArtistBook.norm($0.artist) == k }
            if on { d.follows.append(FollowRow(userID: u, artist: artist)) }
        }
    }

    // ---------- adding / removing songs (admin only) ----------
    func findDuplicate(of t: Track) -> Track? {
        let key = TextTools.norm(TextTools.primaryArtist(t.artist)) + "|" + TextTools.norm(TextTools.cleanTitle(t.title))
        for o in data.tracks {
            if !t.fileName.isEmpty && o.fileName == t.fileName { return o }
            if !t.mediaID.isEmpty && o.mediaID == t.mediaID { return o }
            let k2 = TextTools.norm(TextTools.primaryArtist(o.artist)) + "|" + TextTools.norm(TextTools.cleanTitle(o.title))
            if key == k2 && key != "|" && (t.durationSec == 0 || o.durationSec == 0 || abs(t.durationSec - o.durationSec) <= 3) { return o }
        }
        return nil
    }

    func hasFile(_ fileName: String) -> Bool { return data.tracks.contains(where: { $0.fileName == fileName }) }
    func hasMedia(_ mediaID: String) -> Bool { return data.tracks.contains(where: { $0.mediaID == mediaID }) }

    @discardableResult
    func addTrack(_ t: Track, allowDuplicate: Bool = false) -> Bool {
        if !isAdmin { return false }
        if !allowDuplicate && findDuplicate(of: t) != nil { return false }
        var n = t
        n.id = data.nextTrackID
        n.addedOn = Date()
        if n.category.isEmpty { n.category = GenreTools.fromTags(n.genre) }
        mutate(tracksChanged: true) { $0.tracks.append(n); $0.nextTrackID += 1 }
        return true
    }

    func deleteTrack(_ id: Int) {
        guard isAdmin, let t = track(id: id) else { return }
        if !t.fileName.isEmpty { try? FileManager.default.removeItem(at: Store.libraryURL.appendingPathComponent(t.fileName)) }
        mutate(tracksChanged: true) { d in
            d.tracks.removeAll { $0.id == id }
            d.favorites.removeAll { $0.trackID == id }
            for i in d.playlists.indices { d.playlists[i].trackIDs.removeAll { $0 == id } }
        }
    }

    func fileURL(for t: Track) -> URL? {
        if t.fileName.isEmpty { return nil }
        let u = Store.libraryURL.appendingPathComponent(t.fileName)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    // ---------- plays, lyrics, styles ----------
    func incPlays(_ id: Int) {
        guard let i = data.tracks.firstIndex(where: { $0.id == id }) else { return }
        mutate { $0.tracks[i].playCount += 1 }
    }

    func setLyrics(_ id: Int, _ text: String) {
        guard isAdmin, let i = data.tracks.firstIndex(where: { $0.id == id }) else { return }
        mutate { $0.tracks[i].lyrics = text; $0.tracks[i].lyricsTried = true }
    }

    func saveAutoLyrics(_ id: Int, _ text: String) {
        guard let i = data.tracks.firstIndex(where: { $0.id == id }) else { return }
        mutate { $0.tracks[i].lyrics = text; $0.tracks[i].lyricsTried = true }
    }

    func markLyricsTried(_ id: Int) {
        guard let i = data.tracks.firstIndex(where: { $0.id == id }) else { return }
        mutate { $0.tracks[i].lyricsTried = true }
    }

    func lyricsFor(_ id: Int) -> String { return track(id: id)?.lyrics ?? "" }

    func classifyByTags() {
        var tr = data.tracks
        var changed = false
        for i in tr.indices where tr[i].category.isEmpty && !tr[i].genre.isEmpty {
            let c = GenreTools.fromTags(tr[i].genre)
            if !c.isEmpty { tr[i].category = c; changed = true }
        }
        if changed { mutate(tracksChanged: true) { $0.tracks = tr } }
    }

    func pendingGenreArtists() -> [String] {
        var seen = Set<String>()
        var res: [String] = []
        for t in data.tracks where t.category.isEmpty && seen.insert(t.artist).inserted { res.append(t.artist) }
        return res
    }

    func setCategoryForArtist(_ artist: String, _ category: String) {
        mutate(tracksChanged: true) { d in
            for i in d.tracks.indices where d.tracks[i].artist == artist && d.tracks[i].category.isEmpty { d.tracks[i].category = category }
        }
    }

    private func repairNames() {
        var tr = data.tracks
        var changed = false
        for i in tr.indices where tr[i].artist.isEmpty || tr[i].artist == "Unknown artist" {
            let old = tr[i].title
            var title = TextTools.noEmoji(TextTools.tidyName(old))
            var artist = ""
            TextTools.splitArtistTitle(artist: &artist, title: &title)
            if title.isEmpty { title = old }
            let newArtist = artist.isEmpty ? tr[i].artist : artist
            if title != old || newArtist != tr[i].artist {
                tr[i].title = title
                tr[i].artist = newArtist
                changed = true
            }
        }
        if changed { mutate(tracksChanged: true) { $0.tracks = tr } }
    }

    // ---------- duplicates ----------
    func duplicateGroups() -> [[Track]] {
        var buckets: [String: [Track]] = [:]
        for t in data.tracks {
            let key = TextTools.norm(TextTools.primaryArtist(t.artist)) + "|" + TextTools.norm(TextTools.cleanTitle(t.title))
            if key == "|" { continue }
            buckets[key, default: []].append(t)
        }
        var groups: [[Track]] = []
        for (_, list) in buckets where list.count > 1 {
            var remaining = list.sorted { $0.id < $1.id }
            while !remaining.isEmpty {
                let first = remaining.removeFirst()
                var g = [first]
                var rest: [Track] = []
                for o in remaining {
                    if first.durationSec == 0 || o.durationSec == 0 || abs(o.durationSec - first.durationSec) <= 3 { g.append(o) } else { rest.append(o) }
                }
                remaining = rest
                if g.count > 1 { groups.append(g) }
            }
        }
        return groups.sorted { ($0.first?.title ?? "") < ($1.first?.title ?? "") }
    }

    @discardableResult
    func mergeDuplicates(_ groups: [[Track]]) -> Int {
        guard isAdmin else { return 0 }
        var removed = 0
        for g in groups {
            let ordered = g.sorted {
                if ($0.fileName.isEmpty) != ($1.fileName.isEmpty) { return !$0.fileName.isEmpty }
                if $0.playCount != $1.playCount { return $0.playCount > $1.playCount }
                return $0.id < $1.id
            }
            guard let keep = ordered.first else { continue }
            for other in ordered.dropFirst() {
                let oid = other.id
                let kid = keep.id
                mutate(tracksChanged: true) { d in
                    for i in d.favorites.indices where d.favorites[i].trackID == oid { d.favorites[i].trackID = kid }
                    var seen = Set<FavoriteRow>()
                    d.favorites = d.favorites.filter { seen.insert($0).inserted }
                    for i in d.playlists.indices {
                        d.playlists[i].trackIDs = d.playlists[i].trackIDs.map { $0 == oid ? kid : $0 }
                        var s = Set<Int>()
                        d.playlists[i].trackIDs = d.playlists[i].trackIDs.filter { s.insert($0).inserted }
                    }
                    if let ki = d.tracks.firstIndex(where: { $0.id == kid }) {
                        d.tracks[ki].playCount += other.playCount
                        if d.tracks[ki].lyrics.isEmpty { d.tracks[ki].lyrics = other.lyrics }
                    }
                    d.tracks.removeAll { $0.id == oid }
                }
                if !other.fileName.isEmpty && other.fileName != keep.fileName {
                    try? FileManager.default.removeItem(at: Store.libraryURL.appendingPathComponent(other.fileName))
                }
                removed += 1
            }
        }
        return removed
    }

    // ---------- Listen clips ----------
    var clips: [ListenItem] { return data.clips.filter { $0.userID == uid }.sorted { $0.created > $1.created } }
    var pendingClipCount: Int { return data.clips.filter { $0.status == "pending" || $0.status == "config" }.count }

    func addClip(file: String) -> Int {
        let id = data.nextClipID
        let c = ListenItem(id: id, userID: uid, created: Date(), clipFile: file)
        mutate { $0.clips.append(c); $0.nextClipID += 1 }
        return id
    }

    func updateClip(_ id: Int, _ f: (inout ListenItem) -> Void) {
        guard let i = data.clips.firstIndex(where: { $0.id == id }) else { return }
        mutate { f(&$0.clips[i]) }
    }

    func removeClip(_ id: Int) {
        if let c = data.clips.first(where: { $0.id == id }), !c.clipFile.isEmpty {
            try? FileManager.default.removeItem(at: Listen.folder.appendingPathComponent(c.clipFile))
        }
        mutate { $0.clips.removeAll { $0.id == id } }
    }

    func clearFinishedClips() {
        let u = uid
        let done = data.clips.filter { $0.userID == u && $0.status != "pending" && $0.status != "config" }
        for c in done where !c.clipFile.isEmpty { try? FileManager.default.removeItem(at: Listen.folder.appendingPathComponent(c.clipFile)) }
        mutate { $0.clips.removeAll { $0.userID == u && $0.status != "pending" && $0.status != "config" } }
    }

    func pendingClips() -> [ListenItem] { return data.clips.filter { $0.status == "pending" } }
}
