import Foundation
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers

enum MediaLib {
    static func requestAccess() async -> Bool {
        let st = MPMediaLibrary.authorizationStatus()
        if st == .authorized { return true }
        if st == .denied || st == .restricted { return false }
        return await withCheckedContinuation { c in
            MPMediaLibrary.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    static func assetURL(forID id: String) -> URL? {
        guard let n = UInt64(id) else { return nil }
        let q = MPMediaQuery.songs()
        q.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: n), forProperty: MPMediaItemPropertyPersistentID))
        return q.items?.first?.assetURL
    }

    struct Found {
        var id: String
        var title: String
        var artist: String
        var album: String
        var genre: String
        var duration: Int
    }

    static func allSongs() -> (found: [Found], skipped: Int) {
        var res: [Found] = []
        var skipped = 0
        for it in MPMediaQuery.songs().items ?? [] {
            if it.assetURL == nil { skipped += 1; continue }
            res.append(Found(id: String(it.persistentID), title: it.title ?? "Untitled", artist: it.artist ?? "",
                             album: it.albumTitle ?? "", genre: it.genre ?? "", duration: Int(it.playbackDuration)))
        }
        return (res, skipped)
    }
}

struct FileTags {
    var title = ""
    var artist = ""
    var album = ""
    var genre = ""
    var duration = 0
}

enum Importer {
    static let audioExt: Set<String> = ["mp3", "m4a", "wav", "aac", "flac", "aif", "aiff", "caf", "wma"]
    static let videoExt: Set<String> = ["mp4", "m4v", "mov"]

    static func isMedia(_ url: URL) -> Bool {
        let e = url.pathExtension.lowercased()
        return audioExt.contains(e) || videoExt.contains(e)
    }

    static func isVideo(_ url: URL) -> Bool { return videoExt.contains(url.pathExtension.lowercased()) }

    static func readTags(_ url: URL) async -> FileTags {
        var tags = FileTags()
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration) {
            let s = d.seconds
            if s.isFinite && s > 0 { tags.duration = Int(s) }
        }
        guard let items = try? await asset.load(.metadata) else { return tags }
        for it in items {
            let ck = it.commonKey?.rawValue ?? ""
            let id = it.identifier?.rawValue ?? ""
            guard let v = try? await it.load(.stringValue), !v.isEmpty else { continue }
            if ck == "title" && tags.title.isEmpty { tags.title = v }
            else if ck == "artist" && tags.artist.isEmpty { tags.artist = v }
            else if ck == "albumName" && tags.album.isEmpty { tags.album = v }
            else if tags.genre.isEmpty && (id == AVMetadataIdentifier.id3MetadataContentType.rawValue
                                           || id == AVMetadataIdentifier.iTunesMetadataUserGenre.rawValue
                                           || id == AVMetadataIdentifier.iTunesMetadataPredefinedGenre.rawValue
                                           || id == AVMetadataIdentifier.quickTimeMetadataGenre.rawValue) {
                tags.genre = v
            }
        }
        return tags
    }

    static func uniqueName(_ base: String, ext: String) -> String {
        let safe = base.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        var name = safe + "." + ext
        var n = 2
        while FileManager.default.fileExists(atPath: Store.libraryURL.appendingPathComponent(name).path) {
            name = "\(safe) \(n).\(ext)"
            n += 1
        }
        return name
    }

    static func makeTrack(fileName: String, fallbackArtist: String = "") async -> Track {
        let url = Store.libraryURL.appendingPathComponent(fileName)
        let tags = await readTags(url)
        let stem = (fileName as NSString).deletingPathExtension
        var title = tags.title.isEmpty ? TextTools.noEmoji(TextTools.tidyName(stem)) : tags.title
        var artist = tags.artist.isEmpty ? fallbackArtist : tags.artist
        if tags.title.isEmpty { TextTools.splitArtistTitle(artist: &artist, title: &title) }
        if title.isEmpty { title = stem }
        var t = Track(id: 0, title: title, artist: artist, album: tags.album, genre: tags.genre, durationSec: tags.duration)
        t.fileName = fileName
        t.isVideo = isVideo(url)
        t.category = GenreTools.fromTags(tags.genre)
        return t
    }

    @MainActor
    static func importFiles(_ urls: [URL], store: Store) async -> (added: Int, skipped: Int) {
        var added = 0
        var skipped = 0
        for u in urls {
            let access = u.startAccessingSecurityScopedResource()
            if !isMedia(u) { if access { u.stopAccessingSecurityScopedResource() }; skipped += 1; continue }
            let stem = (u.lastPathComponent as NSString).deletingPathExtension
            let name = uniqueName(stem, ext: u.pathExtension.lowercased())
            let dest = Store.libraryURL.appendingPathComponent(name)
            do { try FileManager.default.copyItem(at: u, to: dest) } catch {
                if access { u.stopAccessingSecurityScopedResource() }
                skipped += 1
                continue
            }
            if access { u.stopAccessingSecurityScopedResource() }
            let t = await makeTrack(fileName: name)
            if store.addTrack(t) { added += 1 } else {
                try? FileManager.default.removeItem(at: dest)
                skipped += 1
            }
        }
        return (added, skipped)
    }

    @MainActor
    static func scanLibraryFolder(store: Store) async -> Int {
        guard store.isAdmin else { return 0 }
        let files = (try? FileManager.default.contentsOfDirectory(at: Store.libraryURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var added = 0
        for f in files where isMedia(f) && !store.hasFile(f.lastPathComponent) {
            let t = await makeTrack(fileName: f.lastPathComponent)
            if store.addTrack(t) { added += 1 }
        }
        return added
    }

    @MainActor
    static func importMusicApp(store: Store) async -> (added: Int, skipped: Int, denied: Bool) {
        if !(await MediaLib.requestAccess()) { return (0, 0, true) }
        let all = MediaLib.allSongs()
        var added = 0
        var skipped = all.skipped
        for s in all.found {
            if store.hasMedia(s.id) { continue }
            var title = TextTools.noEmoji(s.title)
            var artist = s.artist
            if artist.isEmpty { TextTools.splitArtistTitle(artist: &artist, title: &title) }
            var t = Track(id: 0, title: title, artist: artist, album: s.album, genre: s.genre, durationSec: s.duration)
            t.mediaID = s.id
            t.category = GenreTools.fromTags(s.genre)
            if store.addTrack(t) { added += 1 } else { skipped += 1 }
        }
        return (added, skipped, false)
    }
}
