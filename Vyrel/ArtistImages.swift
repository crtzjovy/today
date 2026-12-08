import SwiftUI

@MainActor
final class ArtistImages: ObservableObject {
    @Published private(set) var urls: [String: String] = [:]
    private var fetched: [String: Date] = [:]
    private var queue: [String] = []
    private var running = false

    private let refreshDays: Double = 30
    private let retryNoneDays: Double = 7

    private var fileURL: URL { return Store.supportURL.appendingPathComponent("artist-images.json") }

    private struct Saved: Codable {
        var urls: [String: String]
        var fetched: [String: Date]
    }

    init() {
        if let d = try? Data(contentsOf: fileURL), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            urls = s.urls
            fetched = s.fetched
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(Saved(urls: urls, fetched: fetched)) { try? d.write(to: fileURL, options: .atomic) }
    }

    func url(for name: String) -> URL? {
        guard let s = urls[ArtistBook.norm(name)], !s.isEmpty else { return nil }
        return URL(string: s)
    }

    func fetchMissing(_ names: [String]) {
        for n in names {
            let k = ArtistBook.norm(n)
            if k.isEmpty || queue.contains(n) { continue }
            if let when = fetched[k] {
                let age = Date().timeIntervalSince(when) / 86400
                let has = !(urls[k] ?? "").isEmpty
                if has && age < refreshDays { continue }
                if !has && age < retryNoneDays { continue }
            }
            queue.append(n)
        }
        if running || queue.isEmpty { return }
        running = true
        Task { await work() }
    }

    private func letters(_ s: String) -> String { return String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }

    private func work() async {
        while !queue.isEmpty {
            let name = queue.removeFirst()
            let k = ArtistBook.norm(name)
            do {
                let q = GenreTools.firstArtist(name)
                let j = try await Net.json("https://api.deezer.com/search/artist?q=\(Net.enc(q))&limit=5")
                let rows = Net.array(Net.dict(j)?["data"])
                var pic = ""
                let a1 = letters(q)
                for r in rows {
                    let a2 = letters(Net.str(r, "name"))
                    if a1.isEmpty || a2.isEmpty || !(a1 == a2 || a1.contains(a2) || a2.contains(a1)) { continue }
                    var p = Net.str(r, "picture_xl")
                    if p.isEmpty { p = Net.str(r, "picture_big") }
                    if p.isEmpty { p = Net.str(r, "picture_medium") }
                    if !p.isEmpty && !p.contains("/artist//") { pic = p; break }
                }
                urls[k] = pic
                fetched[k] = Date()
                save()
            } catch {
                if Net.isOfflineError(error) { queue.removeAll(); break }
                urls[k] = urls[k] ?? ""
                fetched[k] = Date()
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        running = false
    }
}

struct ArtistAvatar: View {
    let name: String
    var size: CGFloat = 48
    @EnvironmentObject var images: ArtistImages

    var body: some View {
        Group {
            if let u = images.url(for: name) {
                AsyncImage(url: u) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFill()
                    } else {
                        fallback
                    }
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallback: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Theme.seedColor(name), Theme.seedColor(name, saturation: 0.7, brightness: 0.42, shift: 0.08)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(String(name.trimmed.first.map { String($0) } ?? "?").uppercased())
                .font(.system(size: size * 0.42, weight: .bold)).foregroundColor(.white.opacity(0.9))
        }
    }
}
