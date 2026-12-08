import Foundation

enum GenreTools {
    static let cats: [String] = ["Latin", "Reggae & Dancehall", "Amapiano", "Afrobeats", "Hip Hop", "R&B & Soul", "Gospel",
                                 "Jazz & Blues", "Classical", "Country & Folk", "Rock", "Dance & Electronic", "Pop"]
    static let words: [String] = [
        "latin|latino|reggaeton|salsa|bachata|cumbia|merengue",
        "reggae|dancehall|ragga|dub|ska|roots",
        "amapiano|kwaito|gqom|bacardi",
        "afro|afrobeat|afrobeats|afropop|afrofusion|naija|gengetone|bongo|highlife|african|africa|azonto|afroswing|alte",
        "hip|hop|hiphop|rap|trap|drill|grime",
        "rnb|soul|funk|neosoul|motown",
        "gospel|christian|worship|praise|religious|spiritual|inspirational",
        "jazz|blues|swing|bebop",
        "classical|orchestral|opera|symphony|baroque",
        "country|folk|bluegrass",
        "rock|metal|punk|grunge|alternative|indie|emo|hardcore",
        "dance|electro|electronic|edm|house|techno|trance|dubstep|disco|club",
        "pop|kpop|synthpop"
    ]

    static func fromTags(_ g: String) -> String {
        let s = g.lowercased().trimmed
        if s.isEmpty { return "" }
        let rb = s.contains("r&b") || s.contains("r and b") || s.contains("rhythm and blues")
        var toks = Set<String>()
        for part in Rx.split(s, "[^a-z0-9]+", options: []) where !part.isEmpty { toks.insert(part) }
        for i in 0..<cats.count {
            if cats[i] == "R&B & Soul" && rb { return cats[i] }
            for w in words[i].split(separator: "|") where toks.contains(String(w)) { return cats[i] }
        }
        return ""
    }

    private static func letters(_ s: String) -> String {
        return String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func firstArtist(_ a: String) -> String {
        let s = a.trimmed
        let seps = [" & ", ",", " feat", " ft.", " ft ", " x ", " with ", " and ", ";", " / "]
        var cut = s.endIndex
        for sp in seps {
            if let r = s.range(of: sp, options: .caseInsensitive), r.lowerBound > s.startIndex, r.lowerBound < cut { cut = r.lowerBound }
        }
        return String(s[s.startIndex..<cut]).trimmed
    }

    static func lookupArtist(_ artist: String) async -> String {
        let name = firstArtist(artist)
        if name.isEmpty || name.lowercased().hasPrefix("unknown") { return "Other" }
        do {
            let j1 = try await Net.json("https://api.deezer.com/search/artist?q=\(Net.enc(name))&limit=1")
            let found = Net.array(Net.dict(j1)?["data"])
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let first = found.first else { return "Other" }
            let a1 = letters(name)
            let a2 = letters(Net.str(first, "name"))
            if a1.isEmpty || a2.isEmpty || !(a1 == a2 || a1.contains(a2) || a2.contains(a1)) { return "Other" }
            let aid = Net.str(first, "id")
            let j2 = try await Net.json("https://api.deezer.com/artist/\(aid)/top?limit=6")
            let tops = Net.array(Net.dict(j2)?["data"])
            try? await Task.sleep(nanoseconds: 150_000_000)
            var albums: [String] = []
            for t in tops {
                let id = Net.str(Net.dict(t["album"]), "id")
                if !id.isEmpty && !albums.contains(id) { albums.append(id) }
                if albums.count >= 3 { break }
            }
            var votes: [String: Int] = [:]
            for alb in albums {
                let j3 = try await Net.json("https://api.deezer.com/album/\(alb)")
                let gs = Net.array(Net.dict(Net.dict(j3)?["genres"])?["data"])
                try? await Task.sleep(nanoseconds: 150_000_000)
                for gi in gs {
                    let c = fromTags(Net.str(gi, "name"))
                    if !c.isEmpty { votes[c, default: 0] += 1 }
                }
            }
            var best = "Other"
            var bestN = 0
            for (k, v) in votes where v > bestN { best = k; bestN = v }
            return best
        } catch {
            return ""
        }
    }
}
