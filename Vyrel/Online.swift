import Foundation

struct OnlineItem: Identifiable, Hashable {
    var id: String
    var title: String
    var creator: String
    var license: String
}

struct FreeEntry: Identifiable, Hashable {
    var artist: String
    var title: String
    var license: String
    var source: String
    var genre: String
    var url: String
    var item: OnlineItem?
    var key: String
    var id: String { return key }
}

struct TrendSong: Identifiable, Hashable {
    var rank: Int
    var title: String
    var artist: String
    var preview: String
    var id: Int { return rank }
}

struct FreePick: Identifiable, Hashable {
    var artist: String
    var genre: String
    var item: OnlineItem
    var id: String { return item.id }
}

enum OnlineMusic {
    private static let noise: Set<String> = ["official", "video", "audio", "lyrics", "lyric", "mp3", "download", "hd", "hq", "ft", "feat", "featuring", "explicit"]

    static func queryWords(_ query: String) -> [String] {
        var all: [String] = []
        var kept: [String] = []
        for w in Rx.split(query.lowercased(), #"[^\p{L}\p{N}]+"#, options: []) where !w.isEmpty {
            all.append(w)
            if !noise.contains(w) { kept.append(w) }
        }
        return kept.isEmpty ? all : kept
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x == y { return 0 }
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                cur[j] = min(min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost)
            }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }

    static func wordScore(_ w: String, _ tokens: [String]) -> Double {
        var best = 0.0
        for t in tokens {
            if t == w { return 1.0 }
            if w.count >= 3 && (t.hasPrefix(w) || (t.count >= 3 && w.hasPrefix(t))) { best = max(best, 0.9) }
            if w.count >= 4 && t.count >= 4 {
                let d = editDistance(w, t)
                if d <= 1 { best = max(best, 0.85) }
                else if d == 2 && w.count >= 7 { best = max(best, 0.7) }
            }
        }
        return best
    }

    private static func licenseText(_ lic: String, other: String) -> String {
        if lic.contains("publicdomain") { return "Public domain" }
        if lic.contains("creativecommons") { return "Creative Commons" }
        return other
    }

    private static func runQuery(_ q: String, into res: inout [OnlineItem], seen: inout Set<String>) async throws {
        let url = "https://archive.org/advancedsearch.php?q=\(Net.enc(q))&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=creator&fl%5B%5D=licenseurl&rows=100&page=1&output=json"
        let j = try await Net.json(url, timeout: 25)
        let root = Net.dict(j)
        for d in Net.array(Net.dict(root?["response"])?["docs"]) {
            let id = Net.str(d, "identifier")
            if id.isEmpty || seen.contains(id) { continue }
            seen.insert(id)
            res.append(OnlineItem(id: id, title: Net.str(d, "title"), creator: Net.str(d, "creator"),
                                  license: licenseText(Net.str(d, "licenseurl"), other: "see item page")))
        }
    }

    static func search(_ query: String) async throws -> [OnlineItem] {
        let words = queryWords(query)
        if words.isEmpty { return [] }
        var res: [OnlineItem] = []
        var seen = Set<String>()

        var parts: [String] = []
        for (i, w) in words.enumerated() {
            var ww = w
            if i == words.count - 1 && w.count >= 2 { ww += "*" }
            parts.append("(title:\(ww) OR creator:\(ww))")
        }
        var firstErr: Error? = nil
        do { try await runQuery("(" + parts.joined(separator: " AND ") + ") AND mediatype:audio", into: &res, seen: &seen) } catch { firstErr = error }

        if res.count < 15 {
            let anyTerms = words.filter { $0.count >= 2 }.map { $0.count >= 4 ? $0 + "~" : $0 }
            if !anyTerms.isEmpty {
                let terms = anyTerms.joined(separator: " OR ")
                do {
                    try await runQuery("(title:(\(terms)) OR creator:(\(terms))) AND mediatype:audio", into: &res, seen: &seen)
                    firstErr = nil
                } catch {
                    if res.isEmpty && firstErr == nil { firstErr = error }
                    do {
                        let plain = words.filter { $0.count >= 2 }.joined(separator: " OR ")
                        if !plain.isEmpty { try await runQuery("(title:(\(plain)) OR creator:(\(plain))) AND mediatype:audio", into: &res, seen: &seen) }
                        firstErr = nil
                    } catch {
                        if res.isEmpty { firstErr = error }
                    }
                }
            }
        }
        if res.isEmpty, let e = firstErr { throw e }

        let phrase = words.joined(separator: " ")
        var scored: [(Double, OnlineItem)] = []
        for it in res {
            let tokens = Rx.split((it.title + " " + it.creator).lowercased(), #"[^\p{L}\p{N}]+"#, options: []).filter { !$0.isEmpty }
            var sum = 0.0
            for w in words { sum += wordScore(w, tokens) }
            var sc = sum / Double(words.count)
            if tokens.joined(separator: " ").contains(phrase) { sc += 0.15 }
            scored.append((sc, it))
        }
        let ordered = scored.sorted { $0.0 > $1.0 }
        let good = ordered.filter { $0.0 >= 0.5 }.count
        var final: [OnlineItem] = []
        for (s, it) in ordered {
            if good > 0 && s < 0.5 { break }
            if s <= 0 { continue }
            final.append(it)
            if final.count >= 100 { break }
        }
        return final
    }

    static func audioFiles(_ id: String) async throws -> [String] {
        let j = try await Net.json("https://archive.org/metadata/\(Net.enc(id))", timeout: 20)
        let root = Net.dict(j)
        var mp3: [String] = [], mp3Low: [String] = [], other: [String] = []
        for d in Net.array(root?["files"]) {
            let n = Net.str(d, "name")
            let ln = n.lowercased()
            let fmt = Net.str(d, "format").lowercased()
            if Net.str(d, "source").lowercased() == "metadata" { continue }
            if ln.hasSuffix(".mp3") && fmt.contains("mp3") {
                if fmt.contains("64kbps") { mp3Low.append(n) } else { mp3.append(n) }
            } else if ln.hasSuffix(".m4a") || ln.hasSuffix(".flac") || ln.hasSuffix(".wav") || ln.hasSuffix(".aac") {
                other.append(n)
            }
        }
        if !mp3.isEmpty { return mp3 }
        if !mp3Low.isEmpty { return mp3Low }
        return other
    }

    static func downloadURL(id: String, file: String) -> String {
        let path = file.split(separator: "/").map { Net.enc(String($0)) }.joined(separator: "/")
        return "https://archive.org/download/\(Net.enc(id))/\(path)"
    }

    private static let recentKey = "vyrel.recentSearches"
    static func loadRecent() -> [String] { return UserDefaults.standard.stringArray(forKey: recentKey) ?? [] }
    static func saveRecent(_ q: String) {
        let t = q.trimmed
        if t.isEmpty { return }
        var l = loadRecent().filter { $0.lowercased() != t.lowercased() }
        l.insert(t, at: 0)
        UserDefaults.standard.set(Array(l.prefix(12)), forKey: recentKey)
    }
    static func removeRecent(_ q: String) { UserDefaults.standard.set(loadRecent().filter { $0 != q }, forKey: recentKey) }
    static func clearRecent() { UserDefaults.standard.removeObject(forKey: recentKey) }
}

enum TrendingData {
    static let countries: [(code: String, name: String)] = [
        ("world", "Worldwide"), ("ug", "Uganda"), ("ke", "Kenya"), ("tz", "Tanzania"), ("ng", "Nigeria"), ("gh", "Ghana"),
        ("za", "South Africa"), ("us", "United States"), ("gb", "United Kingdom"), ("ca", "Canada"), ("fr", "France"),
        ("de", "Germany"), ("br", "Brazil"), ("in", "India"), ("au", "Australia")
    ]

    static func chartSongs() async throws -> [TrendSong] {
        var res: [TrendSong] = []
        let j = try await Net.json("https://api.deezer.com/chart/0/tracks?limit=25")
        let rows = Net.array(Net.dict(j)?["data"])
        var n = 0
        for d in rows {
            let title = Net.str(d, "title")
            if title.isEmpty { continue }
            n += 1
            res.append(TrendSong(rank: n, title: title, artist: Net.str(Net.dict(d["artist"]), "name"), preview: Net.str(d, "preview")))
        }
        return res
    }

    private static func appleChart(_ cc: String) async throws -> [TrendSong] {
        let url = "https://rss.marketingtools.apple.com/api/v2/\(cc.lowercased())/music/most-played/25/songs.json"
        let j = try await Net.json(url)
        let rows = Net.array(Net.dict(Net.dict(j)?["feed"])?["results"])
        var res: [TrendSong] = []
        var n = 0
        for d in rows {
            let title = Net.str(d, "name")
            if title.isEmpty { continue }
            n += 1
            res.append(TrendSong(rank: n, title: title, artist: Net.str(d, "artistName"), preview: ""))
        }
        return res
    }

    static func chartFor(_ country: String) async throws -> (songs: [TrendSong], note: String) {
        var note = ""
        if country != "world" {
            if let a = try? await appleChart(country), !a.isEmpty { return (a, "") }
            note = "No chart for that country right now - showing the worldwide chart."
        }
        let s = try await chartSongs()
        return (s, note)
    }

    static func findPreview(artist: String, title: String) async -> String {
        let t = Rx.replace(title, #"\s*[\(\[].*?[\)\]]"#, with: "").trimmed
        let a = (Rx.split(artist, #"\s*(?:&|,| feat\.? | ft\.? | x )\s*"#).first ?? artist).trimmed
        for q in ["artist:\"\(a)\" track:\"\(t)\"", "\(a) \(t)"] {
            if let rows = try? await Net.json("https://api.deezer.com/search?q=\(Net.enc(q))&limit=1") {
                for d in Net.array(Net.dict(rows)?["data"]) {
                    let p = Net.str(d, "preview")
                    if !p.isEmpty { return p }
                }
            }
        }
        return ""
    }

    private static func terms(for genre: String) -> [String] {
        let g = genre.lowercased()
        var t: [String] = []
        func add(_ s: String) { if !t.contains(s) { t.append(s) } }
        if g.contains("hip") || g.contains("rap") { add("hip hop") }
        if g.contains("electro") || g.contains("dance") || g.contains("house") || g.contains("techno") { add("electronic") }
        if g.contains("pop") { add("pop") }
        if g.contains("rock") || g.contains("metal") || g.contains("punk") || g.contains("indie") { add("rock") }
        if g.contains("reggae") || g.contains("dancehall") { add("reggae") }
        if g.contains("jazz") || g.contains("blues") { add("jazz") }
        if g.contains("soul") || g.contains("r&b") || g.contains("rnb") { add("soul") }
        if g.contains("afro") || g.contains("african") || g.contains("world") || g.contains("latin") { add("world") }
        if g.contains("classical") || g.contains("folk") || g.contains("acoustic") { add("acoustic") }
        if g.contains("gospel") || g.contains("ambient") || g.contains("chill") { add("ambient") }
        return t
    }

    static func netlabelItems(term: String, limit: Int, avoid: Set<String>) async -> [FreePick] {
        var res: [FreePick] = []
        var seen = Set<String>()
        let baseQ = "collection:netlabels AND mediatype:audio AND subject:(\"\(term)\")"
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        let since = f.string(from: Calendar.current.date(byAdding: .month, value: -18, to: Date()) ?? Date())
        let toDate = f.string(from: Date().addingTimeInterval(2 * 86400))
        var got = 0
        for pass in 1...2 {
            let q = pass == 1 ? baseQ + " AND publicdate:[\(since) TO \(toDate)]" : baseQ
            let srt = pass == 1 ? "downloads+desc" : "publicdate+desc"
            let url = "https://archive.org/advancedsearch.php?q=\(Net.enc(q))&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=creator&fl%5B%5D=licenseurl&rows=30&page=1&output=json&sort%5B%5D=\(srt)"
            if let root = try? await Net.json(url, timeout: 20) {
                for d in Net.array(Net.dict(Net.dict(root)?["response"])?["docs"]) {
                    let creator = Net.str(d, "creator")
                    let id = Net.str(d, "identifier")
                    if creator.isEmpty || id.isEmpty || seen.contains(creator.lowercased()) || avoid.contains(creator.lowercased()) { continue }
                    seen.insert(creator.lowercased())
                    let lic = Net.str(d, "licenseurl")
                    let it = OnlineItem(id: id, title: Net.str(d, "title"), creator: creator,
                                        license: lic.contains("publicdomain") ? "Public domain" : (lic.contains("creativecommons") ? "Creative Commons" : "Free (netlabel)"))
                    res.append(FreePick(artist: creator, genre: term, item: it))
                    got += 1
                    if got >= limit { break }
                }
            }
            if got > 0 { break }
        }
        return res
    }

    static func freePicks(libraryGenres: [String], libraryArtists: [String]) async -> (picks: [FreePick], note: String) {
        var termList: [String] = []
        for g in libraryGenres { for t in terms(for: g) where !termList.contains(t) { termList.append(t) } }
        var note: String
        if termList.isEmpty {
            termList = ["electronic", "hip hop", "pop", "rock"]
            note = "Popular free music (add more songs and this will follow your taste)"
        } else {
            note = "From the genres in your library: " + termList.prefix(5).joined(separator: ", ")
        }
        let mine = Set(libraryArtists.map { $0.lowercased() })
        var res: [FreePick] = []
        for t in termList.prefix(5) {
            if res.count >= 12 { break }
            res.append(contentsOf: await netlabelItems(term: t, limit: 4, avoid: mine))
        }
        return (res, note)
    }
}

enum FreeMusicData {
    static let genres: [(name: String, cc: String, ia: String)] = [
        ("Hip hop", "hip_hop", "hip hop"), ("Electronic", "electronic", "electronic"), ("Pop", "pop", "pop"), ("Rock", "rock", "rock"),
        ("Chill / Ambient", "chill", "ambient"), ("R&B / Soul", "soul", "soul"), ("Reggae", "reggae", "reggae"), ("Jazz", "jazz", "jazz"),
        ("Acoustic", "acoustic", "acoustic"), ("Instrumental", "instrumental", "instrumental"), ("Afro / World", "world", "world")
    ]

    static func ccMixter(tag: String, genre: String, maxCount: Int) async throws -> [FreeEntry] {
        let url = "https://ccmixter.org/api/query?f=json&reqtags=remix&tags=\(Net.enc(tag))&sort=date&ord=desc&limit=60"
        let j = try await Net.json(url)
        let root = Net.array(j)
        var res: [FreeEntry] = []
        var perArtist: [String: Int] = [:]
        for d in root {
            var mp3 = ""
            for f in Net.array(d["files"]) {
                let du = Net.str(f, "download_url")
                var clean = du
                if let q = clean.firstIndex(of: "?") { clean = String(clean[clean.startIndex..<q]) }
                if !du.isEmpty && clean.lowercased().hasSuffix(".mp3") { mp3 = du; break }
            }
            if mp3.isEmpty { continue }
            let title = Net.str(d, "upload_name")
            var artist = Net.str(d, "user_real_name")
            if artist.isEmpty { artist = Net.str(d, "user_name") }
            if title.isEmpty || artist.isEmpty { continue }
            let lic = Net.str(d, "license_name")
            let n = perArtist[artist.lowercased()] ?? 0
            if n >= 2 { continue }
            perArtist[artist.lowercased()] = n + 1
            res.append(FreeEntry(artist: artist, title: title, license: lic.isEmpty ? "Creative Commons" : "CC " + lic,
                                 source: "ccMixter", genre: genre, url: mp3, item: nil, key: "cc:" + mp3))
            if res.count >= maxCount { break }
        }
        return res
    }

    static func netlabel(term: String, genre: String) async -> [FreeEntry] {
        let picks = await TrendingData.netlabelItems(term: term, limit: 14, avoid: [])
        return picks.map {
            FreeEntry(artist: $0.artist, title: $0.item.title, license: $0.item.license, source: "Internet Archive",
                      genre: genre, url: "", item: $0.item, key: "ia:" + $0.item.id)
        }
    }

    static func load(_ genreIndex: Int) async throws -> [FreeEntry] {
        let g = genres[genreIndex]
        var a: [FreeEntry] = []
        var firstErr: Error? = nil
        do { a = try await ccMixter(tag: g.cc, genre: g.name, maxCount: 14) } catch { firstErr = error }
        let b = await netlabel(term: g.ia, genre: g.name)
        if a.isEmpty && b.isEmpty, let e = firstErr { throw e }
        var res: [FreeEntry] = []
        var i = 0
        while i < a.count || i < b.count {
            if i < a.count { res.append(a[i]) }
            if i < b.count { res.append(b[i]) }
            i += 1
        }
        return res
    }
}
