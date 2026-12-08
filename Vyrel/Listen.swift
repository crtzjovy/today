import Foundation
import AVFoundation
import Network
import SwiftUI

enum Listen {
    static let folder: URL = {
        let u = Store.supportURL.appendingPathComponent("listen", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static let seconds: Double = 8
}

struct ListenResult {
    var status = "failed"
    var title = ""
    var artist = ""
    var album = ""
    var link = ""
    var message = ""
}

enum SongRecognizer {
    static let endpoint = URL(string: "https://api.audd.io/")!
    private static let tokenKey = "vyrel.auddToken"

    static var token: String { return (UserDefaults.standard.string(forKey: tokenKey) ?? "").trimmed }
    static func saveToken(_ t: String) { UserDefaults.standard.set(t.trimmed, forKey: tokenKey) }

    static func identify(_ clip: URL) async -> ListenResult {
        var res = ListenResult()
        let tok = token
        if tok.isEmpty {
            res.status = "config"
            res.message = "Add your AudD token to identify songs."
            return res
        }
        guard let data = try? Data(contentsOf: clip) else { res.message = "The recording could not be read."; return res }
        let boundary = "----vyrel" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"api_token\"\r\n\r\n\(tok)\r\n")
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"clip.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(data)
        add("\r\n--\(boundary)--\r\n")

        var req = URLRequest(url: endpoint, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue(Net.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        do {
            let (d, resp) = try await URLSession.shared.upload(for: req, from: body)
            if let h = resp as? HTTPURLResponse, h.statusCode >= 500 || h.statusCode == 429 {
                res.status = "retry"; res.message = "The service is busy - the clip is saved and will be tried again."; return res
            }
            if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
                res.status = "failed"; res.message = "The service refused the clip (HTTP \(h.statusCode))."; return res
            }
            guard let root = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
                res.status = "retry"; res.message = "The service answered with something unexpected."; return res
            }
            let st = Net.str(root, "status")
            if st == "success" {
                guard let r = root["result"] as? [String: Any] else { res.status = "nomatch"; res.message = "No match found."; return res }
                res.title = Net.str(r, "title")
                res.artist = Net.str(r, "artist")
                res.album = Net.str(r, "album")
                res.link = Net.str(r, "song_link")
                if res.title.isEmpty { res.status = "nomatch"; res.message = "No match found." } else { res.status = "found" }
                return res
            }
            let er = root["error"] as? [String: Any]
            let code = Int(Net.str(er, "error_code")) ?? 0
            res.message = Net.str(er, "error_message")
            if res.message.isEmpty { res.message = "The service reported an error." }
            res.status = (code == 900 || code == 901 || code == 902) ? "config" : "failed"
            return res
        } catch {
            if Net.isOfflineError(error) || (error as NSError).domain == NSURLErrorDomain {
                res.status = "retry"
                res.message = "Offline - the clip is saved and will be identified when you are online."
            } else {
                res.status = "failed"
                res.message = error.localizedDescription
            }
            return res
        }
    }
}

@MainActor
final class ListenManager: ObservableObject {
    enum Phase { case idle, recording, identifying }

    @Published var phase: Phase = .idle
    @Published var elapsed: Double = 0
    @Published var last: ListenItem?
    @Published var message = ""

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var currentClipURL: URL?
    private let monitor = NWPathMonitor()
    private var online = false
    private weak var store: Store?
    private var processing = false

    func attach(_ store: Store) {
        if self.store != nil { return }
        self.store = store
        monitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in
                guard let self = self else { return }
                let was = self.online
                self.online = ok
                if ok && !was { self.processPending() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "vyrel.net"))
    }

    func start() async {
        guard phase == .idle else { return }
        message = ""
        last = nil
        let granted = await AVAudioApplication.requestRecordPermission()
        if !granted { message = "Allow the microphone for Vyrel in Settings > Vyrel to identify songs."; return }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers])
            try session.setActive(true)
        } catch {
            message = "The microphone could not be started."
            return
        }
        let name = "clip-" + UUID().uuidString + ".wav"
        let url = Listen.folder.appendingPathComponent(name)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        do {
            let r = try AVAudioRecorder(url: url, settings: settings)
            if !r.record() { message = "Recording could not start."; return }
            recorder = r
        } catch {
            message = "Recording could not start."
            return
        }
        currentClipURL = url
        phase = .recording
        elapsed = 0
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.elapsed += 0.1
                if self.elapsed >= Listen.seconds { await self.finishRecording() }
            }
        }
    }

    func cancel() {
        timer?.invalidate()
        recorder?.stop()
        recorder = nil
        if let u = currentClipURL { try? FileManager.default.removeItem(at: u) }
        currentClipURL = nil
        phase = .idle
        restoreSession()
    }

    private func restoreSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setActive(true)
    }

    private func finishRecording() async {
        guard phase == .recording, let store = store, let url = currentClipURL else { return }
        timer?.invalidate()
        recorder?.stop()
        recorder = nil
        restoreSession()
        phase = .identifying
        let id = store.addClip(file: url.lastPathComponent)
        await identify(id)
        phase = .idle
    }

    func stopNow() async { await finishRecording() }

    private func identify(_ id: Int) async {
        guard let store = store, let item = store.clips.first(where: { $0.id == id }) else { return }
        let url = Listen.folder.appendingPathComponent(item.clipFile)
        let r = await SongRecognizer.identify(url)
        apply(r, to: id)
        if let updated = store.clips.first(where: { $0.id == id }) { last = updated }
        if r.status == "retry" || r.status == "config" { message = r.message }
    }

    private func apply(_ r: ListenResult, to id: Int) {
        guard let store = store else { return }
        store.updateClip(id) { c in
            switch r.status {
            case "found":
                c.status = "found"; c.title = r.title; c.artist = r.artist; c.album = r.album; c.link = r.link; c.message = ""
                if !c.clipFile.isEmpty { try? FileManager.default.removeItem(at: Listen.folder.appendingPathComponent(c.clipFile)); c.clipFile = "" }
            case "nomatch":
                c.status = "nomatch"; c.message = r.message
                if !c.clipFile.isEmpty { try? FileManager.default.removeItem(at: Listen.folder.appendingPathComponent(c.clipFile)); c.clipFile = "" }
            case "retry":
                c.status = "pending"; c.message = r.message
            case "config":
                c.status = "config"; c.message = r.message
            default:
                c.status = "failed"; c.message = r.message
            }
        }
    }

    func processPending() {
        guard let store = store, !processing, SongRecognizer.token != "" else { return }
        let todo = store.pendingClips()
        if todo.isEmpty { return }
        processing = true
        Task {
            for c in todo {
                if phase == .recording { break }
                await identify(c.id)
            }
            processing = false
        }
    }

    func tokenChanged() {
        guard let store = store else { return }
        for c in store.clips where c.status == "config" { store.updateClip(c.id) { $0.status = "pending" } }
        processPending()
    }
}

struct ListenView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var listen: ListenManager
    @EnvironmentObject var player: PlayerManager
    @State private var token = ""
    @State private var showToken = false
    @State private var previewMessage = ""
    @State private var searchText: String? = nil

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Theme.raised, lineWidth: 8).frame(width: 150, height: 150)
                        Circle()
                            .trim(from: 0, to: listen.phase == .recording ? min(1, listen.elapsed / Listen.seconds) : 0)
                            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 150, height: 150)
                        Button {
                            Task {
                                if listen.phase == .idle { await listen.start() } else if listen.phase == .recording { listen.cancel() }
                            }
                        } label: {
                            ZStack {
                                Circle().fill(Theme.accent).frame(width: 116, height: 116)
                                if listen.phase == .identifying {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: listen.phase == .recording ? "stop.fill" : "mic.fill")
                                        .font(.system(size: 38, weight: .bold)).foregroundColor(.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(listen.phase == .identifying)
                    }
                    Text(statusLine).font(.subheadline).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                    if !listen.message.isEmpty && listen.phase == .idle {
                        Text(listen.message).font(.footnote).foregroundColor(Theme.accent).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .listRowBackground(Color.clear)
            }

            if let r = listen.last, r.status == "found" {
                Section("Found") { resultCard(r) }
            } else if let r = listen.last, r.status == "nomatch" {
                Section { Text("No match found. Move closer to the sound and try again.").foregroundColor(Theme.muted) }
            }

            Section("AudD token") {
                if SongRecognizer.token.isEmpty || showToken {
                    SecureField("Paste your AudD token", text: $token)
                    Button("Save token") {
                        SongRecognizer.saveToken(token)
                        token = ""
                        showToken = false
                        listen.tokenChanged()
                    }
                    .disabled(token.trimmed.isEmpty)
                    Link("Get a free token at dashboard.audd.io", destination: URL(string: "https://dashboard.audd.io")!)
                        .font(.footnote)
                } else {
                    HStack {
                        Label("Token saved", systemImage: "checkmark.seal.fill").foregroundColor(.green)
                        Spacer()
                        Button("Change") { showToken = true }
                    }
                }
            }

            let clips = store.clips
            Section {
                if clips.isEmpty {
                    Text("Songs you identify appear here.").foregroundColor(Theme.muted)
                }
                ForEach(clips) { c in
                    HStack(spacing: 12) {
                        CoverView(seed: c.title.isEmpty ? "clip" : c.title, size: 42, symbol: icon(c))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.status == "found" ? c.title : statusName(c)).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text(c.status == "found" ? c.artist : (c.message.isEmpty ? c.created.formatted(date: .abbreviated, time: .shortened) : c.message))
                                .font(.caption).foregroundColor(Theme.muted).lineLimit(2)
                        }
                        Spacer()
                        if c.status == "found" {
                            Button { listen.last = c } label: { Image(systemName: "chevron.right").foregroundColor(Theme.muted) }.buttonStyle(.plain)
                        }
                    }
                    .swipeActions { Button(role: .destructive) { store.removeClip(c.id) } label: { Label("Delete", systemImage: "trash") } }
                }
            } header: {
                HStack {
                    Text("History")
                    Spacer()
                    if store.pendingClipCount > 0 {
                        Text("\(store.pendingClipCount) waiting").foregroundColor(Theme.accent)
                    }
                }
            } footer: {
                if !clips.isEmpty {
                    Button("Clear finished") { store.clearFinishedClips() }.font(.footnote)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Listen")
        .navigationDestination(item: $searchText) { q in OnlineSearchView(initialQuery: q) }
        .onAppear { listen.processPending() }
    }

    private var statusLine: String {
        switch listen.phase {
        case .idle: return "Tap the button and hold the phone near the music.\nVyrel listens for \(Int(Listen.seconds)) seconds."
        case .recording: return "Listening... \(max(0, Int(Listen.seconds - listen.elapsed))) s"
        case .identifying: return "Identifying the song..."
        }
    }

    private func statusName(_ c: ListenItem) -> String {
        switch c.status {
        case "pending": return "Waiting for internet"
        case "config": return "Waiting for the token"
        case "nomatch": return "No match"
        default: return "Could not identify"
        }
    }

    private func icon(_ c: ListenItem) -> String {
        switch c.status {
        case "found": return "music.note"
        case "pending", "config": return "clock"
        default: return "questionmark"
        }
    }

    private func resultCard(_ r: ListenItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(r.title).font(.system(size: 22, weight: .bold))
            Text(r.artist).font(.system(size: 16)).foregroundColor(Theme.muted)
            if !r.album.isEmpty { Text(r.album).font(.footnote).foregroundColor(Theme.muted) }
            HStack(spacing: 10) {
                Button {
                    Task {
                        previewMessage = ""
                        let p = await TrendingData.findPreview(artist: r.artist, title: r.title)
                        if p.isEmpty { previewMessage = "No preview found." } else { player.playPreview(title: r.title, artist: r.artist, url: p) }
                    }
                } label: { Label("Preview", systemImage: "play.fill").font(.subheadline.weight(.semibold)) }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                Button { searchText = r.artist + " " + r.title } label: { Label("Find free", systemImage: "magnifyingglass").font(.subheadline.weight(.semibold)) }
                    .buttonStyle(.bordered).tint(Theme.accent)
                if let u = URL(string: r.link), !r.link.isEmpty {
                    Link(destination: u) { Image(systemName: "arrow.up.right.square") }
                }
            }
            if !previewMessage.isEmpty { Text(previewMessage).font(.footnote).foregroundColor(Theme.muted) }
        }
        .padding(.vertical, 4)
    }
}
