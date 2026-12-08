import SwiftUI

struct LyricLine: Identifiable, Hashable {
    var id: Int
    var time: Double
    var text: String
}

enum LyricsTools {
    static let stampPattern = #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#
    static let metaPattern = #"^\s*\[[A-Za-z#]+:.*\]\s*$"#

    static func parse(_ raw: String) -> (lines: [LyricLine], synced: Bool) {
        if raw.isEmpty { return ([], false) }
        guard let re = try? NSRegularExpression(pattern: stampPattern, options: []) else { return ([], false) }
        var res: [LyricLine] = []
        var synced = false
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for line in text.components(separatedBy: "\n") {
            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)
            let ms = re.matches(in: line, options: [], range: full)
            if !ms.isEmpty {
                let txt = re.stringByReplacingMatches(in: line, options: [], range: full, withTemplate: "").trimmed
                for m in ms {
                    let mm = Double(ns.substring(with: m.range(at: 1))) ?? 0
                    let ss = Double(ns.substring(with: m.range(at: 2))) ?? 0
                    var t = mm * 60 + ss
                    if m.range(at: 3).location != NSNotFound { t += Double("0." + ns.substring(with: m.range(at: 3))) ?? 0 }
                    res.append(LyricLine(id: 0, time: t, text: txt))
                }
                synced = true
            } else if !Rx.matches(line, metaPattern, options: []) {
                var l = line
                while l.hasSuffix(" ") || l.hasSuffix("\t") { l.removeLast() }
                res.append(LyricLine(id: 0, time: -1, text: l))
            }
        }
        if synced {
            res = res.filter { $0.time >= 0 }.sorted { $0.time < $1.time }
        } else {
            while let f = res.first, f.text.isEmpty { res.removeFirst() }
            while let l = res.last, l.text.isEmpty { res.removeLast() }
        }
        for i in res.indices { res[i].id = i }
        return (res, synced)
    }

    static func parseForPlayback(_ raw: String, durSec: Double) -> (lines: [LyricLine], synced: Bool, estimated: Bool) {
        let p = parse(raw)
        if p.synced { return (p.lines, true, false) }
        var lines: [LyricLine] = []
        var gap: [Bool] = []
        var pendingBreak = false
        for l in p.lines {
            let tx = l.text.trimmed
            if tx.isEmpty {
                pendingBreak = true
            } else if Rx.matches(tx, #"^[\[\(][^\]\)]{1,40}[\]\)]$"#) &&
                        Rx.matches(tx, #"verse|chorus|hook|bridge|intro|outro|refrain|pre-?chorus|interlude|instrumental|break|drop|skit"#) {
                pendingBreak = true
            } else {
                lines.append(l)
                gap.append(pendingBreak && lines.count > 1)
                pendingBreak = false
            }
        }
        if lines.isEmpty { return (p.lines, false, false) }

        var total: Double = 0
        for i in 0..<lines.count { total += Double(lines[i].text.count) + 12 + (gap[i] ? 26 : 0) }

        var dur = durSec
        var estimated = false
        if dur < 20 {
            dur = max(60, min(480, total * 0.14 + 30))
            estimated = true
        }
        var startT = max(4, min(dur * 0.07, 15))
        var endT = dur - max(6, dur * 0.04)
        if endT <= startT + 10 {
            startT = 2
            endT = max(startT + 10, dur - 2)
        }
        var acc: Double = 0
        for i in 0..<lines.count {
            if gap[i] { acc += 26 }
            lines[i].time = startT + acc / total * (endT - startT)
            acc += Double(lines[i].text.count) + 12
        }
        for i in lines.indices { lines[i].id = i }
        return (lines, true, estimated)
    }

    static func currentIndex(_ lines: [LyricLine], _ pos: Double) -> Int {
        var idx = -1
        for i in 0..<lines.count {
            if lines[i].time <= pos { idx = i } else { break }
        }
        return idx
    }
}

enum LyricsService {
    private static func results(_ query: String) async throws -> [[String: Any]] {
        let j = try await Net.json("https://lrclib.net/api/search?" + query, timeout: 8)
        return Net.array(j)
    }

    private static func dur(_ d: [String: Any]) -> Double { return Double(Net.str(d, "duration")) ?? 0 }

    private static func titleMatches(_ want: String, _ got: String) -> Bool {
        if want.isEmpty || got.count < 3 { return false }
        return want.contains(got) || got.contains(want)
    }

    static func fetchOnlineThrowing(artist artistIn: String, title titleIn: String, durSec: Int, strict: Bool) async throws -> String {
        var title = TextTools.cleanTitle(titleIn)
        var artist = TextTools.tidyName(artistIn)
        if artist == "Unknown artist" { artist = "" }
        if artist.isEmpty { TextTools.splitArtistTitle(artist: &artist, title: &title) }
        if title.isEmpty { return "" }
        let main = TextTools.primaryArtist(artist)

        var all: [[String: Any]] = []
        if !artist.isEmpty {
            all += try await results("track_name=\(Net.enc(title))&artist_name=\(Net.enc(artist))")
            if main != artist { all += try await results("track_name=\(Net.enc(title))&artist_name=\(Net.enc(main))") }
            if all.isEmpty { all += try await results("q=\(Net.enc(main + " " + title))") }
        }
        if all.isEmpty { all += try await results("q=\(Net.enc(title))") }

        let want = TextTools.norm(title)
        var best: [String: Any]? = nil
        var bestScore = -1
        for d in all {
            let hasSync = !Net.str(d, "syncedLyrics").isEmpty
            let hasPlain = !Net.str(d, "plainLyrics").isEmpty
            if !hasSync && !hasPlain { continue }
            if strict && !titleMatches(want, TextTools.norm(Net.str(d, "trackName"))) { continue }
            let nearLen = durSec > 0 && abs(dur(d) - Double(durSec)) <= 3
            if strict && durSec > 0 && !nearLen { continue }
            let score = (hasSync ? 2 : 1) + (nearLen ? 4 : 0)
            if score > bestScore { best = d; bestScore = score }
        }
        if let b = best {
            let s = Net.str(b, "syncedLyrics")
            return s.isEmpty ? Net.str(b, "plainLyrics") : s
        }

        if strict && !artist.isEmpty {
            let wantA = TextTools.norm(main)
            for d in all {
                let gotT = TextTools.norm(Net.str(d, "trackName"))
                let gotA = TextTools.norm(Net.str(d, "artistName"))
                if gotT != want || wantA.isEmpty || gotA.isEmpty { continue }
                if !(gotA.contains(wantA) || wantA.contains(gotA)) { continue }
                var plain = Net.str(d, "plainLyrics")
                if plain.isEmpty && !Net.str(d, "syncedLyrics").isEmpty {
                    plain = Rx.replace(Net.str(d, "syncedLyrics"), LyricsTools.stampPattern, with: "", options: [])
                }
                if !plain.trimmed.isEmpty { return plain.trimmed }
            }
        }
        return ""
    }

    static func fetchOnline(artist: String, title: String, durSec: Int, strict: Bool) async -> String {
        return (try? await fetchOnlineThrowing(artist: artist, title: title, durSec: durSec, strict: strict)) ?? ""
    }
}

@MainActor
final class LyricsAuto: ObservableObject {
    @Published var running = false
    @Published var done = 0
    @Published var total = 0
    @Published var found = 0
    private var cancelled = false

    func cancel() { cancelled = true }

    func run(store: Store) {
        if running { return }
        let todo = store.data.tracks.filter { $0.lyrics.isEmpty && !$0.lyricsTried }
        if todo.isEmpty { return }
        running = true
        cancelled = false
        done = 0
        found = 0
        total = todo.count
        Task {
            for t in todo {
                if cancelled { break }
                do {
                    let text = try await LyricsService.fetchOnlineThrowing(artist: t.artist, title: t.title, durSec: t.durationSec, strict: true)
                    if text.isEmpty { store.markLyricsTried(t.id) } else { store.saveAutoLyrics(t.id, text); found += 1 }
                } catch {
                    if Net.isOfflineError(error) { break }
                    store.markLyricsTried(t.id)
                }
                done += 1
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            running = false
        }
    }
}

struct LyricsView: View {
    @EnvironmentObject var clock: PlaybackClock
    let track: Track
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: PlayerManager

    @State private var lines: [LyricLine] = []
    @State private var synced = false
    @State private var estimated = false
    @State private var searching = false
    @State private var note = ""
    @State private var showEdit = false

    private var raw: String { return track.id > 0 ? store.lyricsFor(track.id) : "" }
    private var key: String { return "\(track.id)|\(raw.count)|\(Int(player.duration))" }

    var body: some View {
        let cur = LyricsTools.currentIndex(lines, clock.position)
        VStack(spacing: 10) {
            if lines.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "text.quote").font(.system(size: 34)).foregroundColor(Theme.muted)
                    Text(track.id > 0 ? "No lyrics for this song yet." : "Lyrics are not available for previews.")
                        .foregroundColor(Theme.muted)
                    if track.id > 0 {
                        Button(searching ? "Searching..." : "Find lyrics online") { findOnline() }
                            .buttonStyle(PillButtonStyle()).frame(maxWidth: 240).disabled(searching)
                        if store.isAdmin {
                            Button("Type or paste lyrics") { showEdit = true }
                                .font(.subheadline.weight(.semibold)).foregroundColor(Theme.accent)
                        }
                    }
                    if !note.isEmpty { Text(note).font(.footnote).foregroundColor(Theme.muted).multilineTextAlignment(.center) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(lines) { l in
                                Text(l.text.isEmpty ? " " : l.text)
                                    .font(.system(size: l.id == cur ? 24 : 20, weight: .bold))
                                    .foregroundColor(l.id == cur ? Theme.accent : (l.id < cur ? Theme.muted.opacity(0.7) : .primary))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(l.id)
                                    .onTapGesture { if l.time >= 0 { player.seek(l.time) } }
                            }
                        }
                        .padding(.vertical, 40)
                        .padding(.horizontal, 6)
                    }
                    .onChange(of: cur) { _, n in
                        if n >= 0 { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(n, anchor: .center) } }
                    }
                }
                HStack {
                    if estimated || (!synced) {
                        Text("Lines are timed automatically").font(.caption).foregroundColor(Theme.muted)
                    }
                    Spacer()
                    if store.isAdmin {
                        Button("Edit") { showEdit = true }.font(.caption.weight(.semibold)).foregroundColor(Theme.accent)
                    }
                }
            }
        }
        .task(id: key) { reload() }
        .sheet(isPresented: $showEdit) { LyricsEditView(track: track) }
    }

    private func reload() {
        let p = LyricsTools.parseForPlayback(raw, durSec: player.duration)
        lines = p.lines
        synced = p.synced
        estimated = p.estimated
    }

    private func findOnline() {
        searching = true
        note = ""
        Task {
            do {
                let text = try await LyricsService.fetchOnlineThrowing(artist: track.artist, title: track.title, durSec: track.durationSec, strict: false)
                if text.isEmpty {
                    store.markLyricsTried(track.id)
                    note = "No lyrics were found for this song."
                } else {
                    store.saveAutoLyrics(track.id, text)
                }
            } catch {
                note = Net.friendlyError(error)
            }
            searching = false
        }
    }
}

struct LyricsEditView: View {
    let track: Track
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var searching = false
    @State private var note = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                TextEditor(text: $text)
                    .padding(8)
                    .scrollContentBackground(.hidden)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised))
                Text("Tip: lines like [01:23.40] Hello world make the lyrics follow the song exactly.")
                    .font(.caption).foregroundColor(Theme.muted)
                if !note.isEmpty { Text(note).font(.footnote).foregroundColor(Theme.accent) }
                HStack {
                    Button(searching ? "Searching..." : "Find online") { find() }.buttonStyle(PillButtonStyle(filled: false)).disabled(searching)
                    Button("Clear") { text = "" }.buttonStyle(PillButtonStyle(filled: false))
                }
            }
            .padding()
            .navigationTitle(track.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { store.setLyrics(track.id, text); dismiss() }
                }
            }
            .onAppear { text = store.lyricsFor(track.id) }
        }
    }

    private func find() {
        searching = true
        note = ""
        Task {
            do {
                let r = try await LyricsService.fetchOnlineThrowing(artist: track.artist, title: track.title, durSec: track.durationSec, strict: false)
                if r.isEmpty { note = "No lyrics were found for this song." } else { text = r }
            } catch {
                note = Net.friendlyError(error)
            }
            searching = false
        }
    }
}
