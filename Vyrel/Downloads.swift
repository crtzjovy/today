import Foundation
import SwiftUI

final class FileFetcher: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cont: CheckedContinuation<URL, Error>?
    private let lock = NSLock()
    var onProgress: ((Int) -> Void)?

    private func finish(_ r: Result<URL, Error>) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        guard let c = c else { return }
        switch r {
        case .success(let u): c.resume(returning: u)
        case .failure(let e): c.resume(throwing: e)
        }
        session?.finishTasksAndInvalidate()
    }

    func download(_ url: URL) async throws -> URL {
        return try await withCheckedThrowingContinuation { c in
            lock.lock()
            cont = c
            lock.unlock()
            let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session = s
            var req = URLRequest(url: url, timeoutInterval: 60)
            req.setValue(Net.userAgent, forHTTPHeaderField: "User-Agent")
            let t = s.downloadTask(with: req)
            task = t
            t.resume()
        }
    }

    func cancel() {
        task?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let h = downloadTask.response as? HTTPURLResponse, h.statusCode >= 400 {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("vyrel-" + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: tmp)
            finish(.success(tmp))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { onProgress?(Int(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) * 100)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let e = error { finish(.failure(e)) }
    }
}

@MainActor
final class DownloadJob: ObservableObject, Identifiable {
    let id = UUID()
    let title: String
    @Published var detail: String
    @Published var status = "Queued"
    @Published var percent = 0
    @Published var lastError = ""
    var savedIDs: [Int] = []
    var cancelled = false
    var fetcher: FileFetcher?
    var work: ((DownloadJob) async -> Void)?

    init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }

    var isFinished: Bool { return status == "Done" || status == "Failed" || status == "Cancelled" }
    var isActive: Bool { return status == "Queued" || status == "Downloading" }
}

@MainActor
final class DownloadManager: ObservableObject {
    @Published var jobs: [DownloadJob] = []
    private var running = false

    var activeCount: Int { return jobs.filter { $0.isActive }.count }

    private func enqueue(_ job: DownloadJob) {
        jobs.insert(job, at: 0)
        startNext()
    }

    private func startNext() {
        if running { return }
        guard let job = jobs.reversed().first(where: { $0.status == "Queued" }) else { return }
        running = true
        Task {
            job.status = "Downloading"
            await job.work?(job)
            if job.status == "Downloading" { job.status = job.cancelled ? "Cancelled" : "Done" }
            running = false
            startNext()
        }
    }

    func cancel(_ job: DownloadJob) {
        job.cancelled = true
        job.fetcher?.cancel()
        if job.status == "Queued" { job.status = "Cancelled" }
    }

    func cancelAll() { for j in jobs where j.isActive { cancel(j) } }
    func clearFinished() { jobs.removeAll { $0.isFinished } }

    func enqueueItem(_ item: OnlineItem, store: Store) {
        let job = DownloadJob(title: item.title.isEmpty ? item.id : item.title, detail: item.creator)
        job.work = { [weak self] j in await self?.runItem(item, j, store) }
        enqueue(job)
    }

    private func runItem(_ item: OnlineItem, _ job: DownloadJob, _ store: Store) async {
        do {
            let files = try await OnlineMusic.audioFiles(item.id)
            if files.isEmpty { fail(job, "This release has no audio files that Vyrel can play."); return }
            var saved = 0
            var skipped = 0
            for (i, f) in files.enumerated() {
                if job.cancelled { return }
                let url = OnlineMusic.downloadURL(id: item.id, file: f)
                let stem = ((f as NSString).lastPathComponent as NSString).deletingPathExtension
                let count = files.count
                let r = await fetchAndStore(url: url, stem: stem, ext: (f as NSString).pathExtension.lowercased(), creator: item.creator, job: job, store: store, progress: { p in
                    job.percent = (i * 100 + p) / count
                })
                if r == .saved { saved += 1 } else if r == .duplicate { skipped += 1 } else if job.cancelled { return }
            }
            job.percent = 100
            job.detail = "\(saved) song\(saved == 1 ? "" : "s") added" + (skipped > 0 ? ", \(skipped) already in the library" : "")
            if saved == 0 && skipped == 0 { fail(job, "Nothing could be downloaded.") }
        } catch {
            if job.cancelled { return }
            fail(job, Net.friendlyError(error))
        }
    }

    func enqueueFile(title: String, creator: String, url: String, store: Store) {
        let job = DownloadJob(title: title, detail: creator)
        job.work = { [weak self] j in
            guard let self = self else { return }
            var ext = (URL(string: url)?.pathExtension ?? "mp3").lowercased()
            if ext.isEmpty { ext = "mp3" }
            let r = await self.fetchAndStore(url: url, stem: creator + " - " + title, ext: ext, creator: creator, job: j, store: store, progress: { p in j.percent = p })
            switch r {
            case .saved: j.detail = "Added to your library"
            case .duplicate: j.detail = "Already in your library"
            case .failed: if !j.cancelled && j.status == "Downloading" { self.fail(j, j.lastError.isEmpty ? "The download failed." : j.lastError) }
            }
        }
        enqueue(job)
    }

    enum StoreResult { case saved, duplicate, failed }

    private func fail(_ job: DownloadJob, _ msg: String) {
        job.lastError = msg
        job.detail = msg
        job.status = "Failed"
    }

    private func fetchAndStore(url: String, stem: String, ext: String, creator: String, job: DownloadJob, store: Store,
                               progress: @escaping (Int) -> Void) async -> StoreResult {
        guard let u = URL(string: url) else { job.lastError = "Bad address."; return .failed }
        let fetcher = FileFetcher()
        fetcher.onProgress = { p in DispatchQueue.main.async { progress(p) } }
        job.fetcher = fetcher
        do {
            let tmp = try await fetcher.download(u)
            let name = Importer.uniqueName(TextTools.tidyName(stem), ext: ext.isEmpty ? "mp3" : ext)
            let dest = Store.libraryURL.appendingPathComponent(name)
            try FileManager.default.moveItem(at: tmp, to: dest)
            let t = await Importer.makeTrack(fileName: name, fallbackArtist: creator)
            if store.findDuplicate(of: t) != nil {
                try? FileManager.default.removeItem(at: dest)
                return .duplicate
            }
            if store.addTrack(t) {
                if let added = store.data.tracks.last(where: { $0.fileName == name }) { job.savedIDs.append(added.id) }
                return .saved
            }
            try? FileManager.default.removeItem(at: dest)
            job.lastError = "Only the admin can add songs to the library."
            return .failed
        } catch {
            job.lastError = job.cancelled ? "Cancelled" : Net.friendlyError(error)
            return .failed
        }
    }
}

struct DownloadRow: View {
    @ObservedObject var job: DownloadJob
    @EnvironmentObject var manager: DownloadManager
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: PlayerManager

    private var subtitle: String {
        if job.status == "Done" || job.status == "Queued" { return "\(job.status)  \(job.detail)" }
        return job.detail.isEmpty ? job.status : job.detail
    }

    var body: some View {
        HStack(spacing: 12) {
            CoverView(seed: job.title, size: 46, symbol: icon)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                if job.status == "Downloading" {
                    ProgressView(value: Double(job.percent), total: 100).tint(Theme.accent)
                    Text("\(job.percent)%  \(job.detail)").font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                } else {
                    Text(subtitle).font(.caption).foregroundColor(job.status == "Failed" ? Theme.accent : Theme.muted).lineLimit(2)
                }
            }
            Spacer()
            if job.isActive {
                Button { manager.cancel(job) } label: { Image(systemName: "xmark.circle.fill").font(.title3).foregroundColor(Theme.muted) }
                    .buttonStyle(.plain)
            } else if !job.savedIDs.isEmpty {
                Button {
                    let list = job.savedIDs.compactMap { store.track(id: $0) }
                    if !list.isEmpty { player.play(list, startAt: 0) }
                } label: { Image(systemName: "play.circle.fill").font(.title2).foregroundColor(Theme.accent) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private var icon: String {
        switch job.status {
        case "Done": return "checkmark"
        case "Failed": return "exclamationmark.triangle"
        case "Cancelled": return "xmark"
        default: return "arrow.down"
        }
    }
}

struct DownloadsView: View {
    @EnvironmentObject var manager: DownloadManager

    var body: some View {
        List {
            if manager.jobs.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle").font(.system(size: 40)).foregroundColor(Theme.muted)
                    Text("No downloads yet").font(.headline)
                    Text("Songs you download from Search or Free music show up here while they transfer.")
                        .font(.footnote).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40)
                .listRowBackground(Color.clear)
            }
            ForEach(manager.jobs) { j in DownloadRow(job: j) }
        }
        .listStyle(.plain)
        .navigationTitle("Downloads")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Cancel all") { manager.cancelAll() }
                    Button("Clear finished") { manager.clearFinished() }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
}
