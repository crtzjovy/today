import Foundation

enum Rx {
    static func replace(_ s: String, _ pattern: String, with t: String = " ",
                        options: NSRegularExpression.Options = [.caseInsensitive]) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return s }
        return re.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: (s as NSString).length), withTemplate: t)
    }

    static func matches(_ s: String, _ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return false }
        return re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    static func split(_ s: String, _ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [s] }
        let ns = s as NSString
        var out: [String] = []
        var last = 0
        for m in re.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: last, length: max(0, m.range.location - last))))
            last = m.range.location + m.range.length
        }
        out.append(ns.substring(from: last))
        return out
    }

    static func group1(_ s: String, _ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        let r = m.range(at: 1)
        if r.location == NSNotFound { return nil }
        return ns.substring(with: r)
    }
}

enum TextTools {
    static func tidyName(_ s: String) -> String {
        let orig = s
        var x = s.replacingOccurrences(of: "_", with: " ")
        x = Rx.replace(x, #"[\(\[][^\)\]]*\b(official|lyrics?|audio|video|visuali[sz]er|hd|hq|4k|mp3|download|clip)\b[^\)\]]*[\)\]]"#)
        x = Rx.replace(x, #"(https?://\S+|www\.\S+)"#)
        x = Rx.replace(x, #"\b\S+\.(com|net|org|ug|ng|ke)\b"#)
        x = Rx.replace(x, #"\b(official\s+(music\s+)?(video|audio)|lyric\s+video|free\s+download|320\s*kbps|128\s*kbps)\b"#)
        x = Rx.replace(x, #"\s+"#)
        let res = x.trimmingCharacters(in: CharacterSet(charactersIn: " -.|"))
        if res.isEmpty { return orig.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces) }
        return res
    }

    static func splitArtistTitle(artist: inout String, title: inout String) {
        if !artist.isEmpty && artist != "Unknown artist" { return }
        if let r = title.range(of: " - "), r.lowerBound > title.startIndex, r.upperBound < title.endIndex {
            let a = String(title[title.startIndex..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let t = String(title[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            artist = a
            title = t
        }
    }

    static func primaryArtist(_ name: String) -> String {
        let parts = ArtistBook.parts(name)
        return parts.first ?? name.trimmingCharacters(in: .whitespaces)
    }

    static func cleanTitle(_ s: String) -> String {
        var x = tidyName(s)
        x = Rx.replace(x, #"[\(\[].*?[\)\]]"#)
        x = Rx.replace(x, #"\b(slowed|reverb|sped\s*up|speed\s*up|nightcore|remastered|remaster)\b"#)
        x = Rx.replace(x, #"\s+"#)
        return x.trimmingCharacters(in: CharacterSet(charactersIn: " -."))
    }

    static func norm(_ s: String) -> String {
        return Rx.replace(s.lowercased(), #"[^a-z0-9]"#, with: "", options: [])
    }

    static func mmss(_ sec: Double) -> String {
        if !sec.isFinite || sec < 0 { return "0:00" }
        let t = Int(sec)
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    static func noEmoji(_ s: String) -> String {
        let cleaned = s.unicodeScalars.filter { !($0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000)) }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: cleaned)
        return String(out).trimmingCharacters(in: .whitespaces)
    }
}

struct ArtistBook {
    static let sepPattern = #"\s*(?:,|;|&|/|\+)\s*|\s+(?:feat(?:uring)?\.?|ft\.?|with|and|vs\.?|x)\s+"#
    static let featPattern = #"(?<![\p{L}\p{N}])(?:feat(?:uring)?\.?|ft\.?)\s+([^()\[\]]+)"#

    static let wholeNames: Set<String> = Set([
        "Earth, Wind & Fire", "Tyler, The Creator", "Florence and the Machine", "Mumford & Sons", "Hall & Oates",
        "Simon & Garfunkel", "Crosby, Stills & Nash", "Brooks & Dunn", "Years & Years", "Of Monsters and Men",
        "Kool & The Gang", "Sly & The Family Stone", "Peter, Paul and Mary", "Chase & Status", "Coheed and Cambria",
        "Bell Biv DeVoe", "Gladys Knight & The Pips", "Diana Ross & The Supremes", "Marvin Gaye & Tammi Terrell",
        "Florence + The Machine", "Nathaniel Rateliff & The Night Sweats", "Prince & The Revolution",
        "Bob Marley & The Wailers", "Tom Petty and the Heartbreakers", "Huey Lewis and the News", "Rae Sremmurd",
        "Black Coffee", "Sofi Tukker", "Majid Jordan", "P-Square", "Jedward", "Bone Thugs-N-Harmony", "Emerson, Lake & Palmer"
    ].map { ArtistBook.norm($0) })

    var solo: [String: String] = [:]

    static func norm(_ s: String) -> String {
        var x = Rx.replace(s.lowercased(), #"[^\p{L}\p{N}]+"#, with: " ", options: [])
        x = x.trimmingCharacters(in: .whitespaces)
        if x.hasPrefix("the ") { x = String(x.dropFirst(4)) }
        return x
    }

    static func clean(_ s: String) -> String {
        return s.replacingOccurrences(of: "(", with: " ").replacingOccurrences(of: ")", with: " ")
            .replacingOccurrences(of: "[", with: " ").replacingOccurrences(of: "]", with: " ")
    }

    static func hasSep(_ s: String) -> Bool {
        if wholeNames.contains(norm(s)) { return false }
        return Rx.matches(clean(s), sepPattern)
    }

    static func parts(_ s: String) -> [String] {
        if !hasSep(s) { let t = s.trimmingCharacters(in: .whitespaces); return t.isEmpty ? [] : [t] }
        return Rx.split(clean(s), sepPattern).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func featNames(_ title: String) -> [String] {
        if title.isEmpty { return [] }
        guard var v = Rx.group1(title, featPattern) else { return [] }
        if let r = v.range(of: " - ") { v = String(v[v.startIndex..<r.lowerBound]) }
        var out: [String] = []
        for p in Rx.split(v, sepPattern) {
            let t = p.trimmingCharacters(in: CharacterSet(charactersIn: ".- ")).trimmingCharacters(in: .whitespaces)
            if t.count >= 2 { out.append(t) }
        }
        return out
    }

    init(tracks: [Track]) {
        var names: [String] = []
        for t in tracks {
            names.append(t.artist)
            names.append(contentsOf: ArtistBook.featNames(t.title))
        }
        solo = ArtistBook.buildSolo(names)
    }

    static func decompose(_ words: [String], _ start: Int, _ known: [String: String], _ selfKey: String, _ found: inout [String]) -> Bool {
        if start >= words.count { return true }
        var n = words.count - start
        while n >= 1 {
            let cand = words[start..<(start + n)].joined(separator: " ")
            if cand != selfKey && cand.count >= 3, let nm = known[cand] {
                let keep = found.count
                found.append(nm)
                if decompose(words, start + n, known, selfKey, &found) { return true }
                found.removeSubrange(keep..<found.count)
            }
            n -= 1
        }
        return false
    }

    static func buildSolo(_ names: [String]) -> [String: String] {
        var bas: [String: String] = [:]
        for n in names where !n.isEmpty && !hasSep(n) {
            let k = norm(n)
            if !k.isEmpty && bas[k] == nil { bas[k] = n }
        }
        for n in names where !n.isEmpty && hasSep(n) {
            for part in parts(n) {
                let pk = norm(part)
                if !pk.isEmpty && bas[pk] == nil { bas[pk] = part }
            }
        }
        var solo = bas
        for (k, _) in bas {
            let words = k.split(separator: " ").map { String($0) }
            if words.count >= 2 {
                var found: [String] = []
                if decompose(words, 0, bas, k, &found) && found.count >= 2 { solo.removeValue(forKey: k) }
            }
        }
        return solo
    }

    func credits(_ s: String) -> [String] {
        let k = ArtistBook.norm(s)
        if s.isEmpty || k.isEmpty || solo[k] != nil { return [solo[k] ?? s] }
        let ps: [String] = ArtistBook.hasSep(s) ? ArtistBook.parts(s) : [s]
        var found: [String] = []
        var seen = Set<String>()
        for part in ps {
            let pk = ArtistBook.norm(part)
            if pk.isEmpty { continue }
            var names: [String] = []
            if let nm = solo[pk] {
                names.append(nm)
            } else {
                let w = pk.split(separator: " ").map { String($0) }
                var o: [String] = []
                if w.count >= 2 && ArtistBook.decompose(w, 0, solo, pk, &o) { names.append(contentsOf: o) } else { names.append(part) }
            }
            for nm in names where seen.insert(ArtistBook.norm(nm)).inserted { found.append(nm) }
        }
        return found.isEmpty ? [s] : found
    }

    func creditsAll(artist: String, title: String) -> [String] {
        var res = credits(artist)
        var seen = Set(res.map { ArtistBook.norm($0) })
        for f in ArtistBook.featNames(title) {
            let k = ArtistBook.norm(f)
            if k.isEmpty || !seen.insert(k).inserted { continue }
            res.append(solo[k] ?? f)
        }
        return res
    }

    func pageArtists(artist: String, title: String) -> [String] {
        let all = creditsAll(artist: artist, title: title)
        if all.count > 1 { return [all[0]] }
        return all
    }

    func displayArtist(_ t: Track) -> String {
        if t.artist.isEmpty && t.title.isEmpty { return t.artist }
        let r = creditsAll(artist: t.artist, title: t.title).joined(separator: ", ")
        return r.isEmpty ? t.artist : r
    }
}
