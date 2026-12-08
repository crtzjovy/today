import SwiftUI
import UIKit
import Network
import CoreImage
import CoreImage.CIFilterBuiltins

// ---------- helpers ----------
enum LocalNet {
    // The phone's address on Wi-Fi, or on its own Personal Hotspot.
    static func ipv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var found: [String: String] = [:]
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let i = cur.pointee
            if let sa = i.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
               (Int32(i.ifa_flags) & IFF_UP) != 0, (Int32(i.ifa_flags) & IFF_LOOPBACK) == 0 {
                let name = String(cString: i.ifa_name)
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let a = String(cString: host)
                    if !a.hasPrefix("169.254") { found[name] = a }
                }
            }
            p = i.ifa_next
        }
        for n in ["en0", "bridge100"] { if let a = found[n] { return a } }
        for (n, a) in found.sorted(by: { $0.key < $1.key }) where n.hasPrefix("en") || n.hasPrefix("bridge") { return a }
        return nil
    }

    static func qr(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let big = out.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(big, from: big.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct SharedFile {
    let id: Int
    let name: String
    let title: String
    let artist: String
    let url: URL
    let size: Int64
}

// ---------- one browser connection ----------
final class ShareConn {
    private let c: NWConnection
    private let hub: ShareServer
    private var buf = Data()

    init(_ c: NWConnection, hub: ShareServer) {
        self.c = c
        self.hub = hub
    }

    func start() {
        c.start(queue: hub.queue)
        readHead()
    }

    private func readHead() {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, done, err in
            if let d = data { buf.append(d) }
            if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[buf.startIndex..<r.lowerBound], as: UTF8.self)
                let rest = Data(buf[r.upperBound...])
                route(head, rest)
            } else if err != nil || done || buf.count > 65536 {
                c.cancel()
            } else {
                readHead()
            }
        }
    }

    private func route(_ head: String, _ rest: Data) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { c.cancel(); return }
        let method = String(parts[0])
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            if let i = l.firstIndex(of: ":") {
                headers[l[l.startIndex..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
        }
        guard let comps = URLComponents(string: String(parts[1])) else { reply(400, "text/plain", "Bad request"); return }
        let prefix = "/" + hub.token
        var path = comps.path
        if path == prefix { redirect(prefix + "/"); return }
        guard path.hasPrefix(prefix + "/") else { reply(404, "text/plain", "Not found"); return }
        path = String(path.dropFirst(prefix.count))

        if method == "GET" && path == "/" {
            reply(200, "text/html; charset=utf-8", hub.page())
        } else if method == "GET" && path.hasPrefix("/f/") {
            let seg = path.split(separator: "/")
            if seg.count >= 2, let id = Int(seg[1]), let f = hub.files.first(where: { $0.id == id }) { stream(f) }
            else { reply(404, "text/plain", "Not found") }
        } else if method == "PUT" && path == "/up" {
            let name = comps.queryItems?.first(where: { $0.name == "name" })?.value ?? "song.mp3"
            upload(name: name, headers: headers, first: rest)
        } else {
            reply(404, "text/plain", "Not found")
        }
    }

    // ---------- replies ----------
    private func reason(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 302: return "Found"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 411: return "Length Required"
        case 415: return "Unsupported Media Type"
        default: return "Error"
        }
    }

    private func reply(_ code: Int, _ type: String, _ body: String) {
        let b = Data(body.utf8)
        let h = "HTTP/1.1 \(code) \(reason(code))\r\nContent-Type: \(type)\r\nContent-Length: \(b.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        var out = Data(h.utf8)
        out.append(b)
        c.send(content: out, completion: .contentProcessed { [self] _ in c.cancel() })
    }

    private func redirect(_ to: String) {
        let h = "HTTP/1.1 302 Found\r\nLocation: \(to)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        c.send(content: Data(h.utf8), completion: .contentProcessed { [self] _ in c.cancel() })
    }

    // ---------- sending a song ----------
    private func stream(_ f: SharedFile) {
        guard let fh = try? FileHandle(forReadingFrom: f.url) else { reply(404, "text/plain", "Not found"); return }
        let ascii = String(f.name.unicodeScalars.map { $0.isASCII && $0 != "\"" && $0 != "\\" ? Character($0) : "_" })
        let utf = f.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "song"
        let h = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(f.size)\r\n"
            + "Content-Disposition: attachment; filename=\"\(ascii)\"; filename*=UTF-8''\(utf)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(h.utf8), completion: .contentProcessed { [self] err in
            if err != nil { fh.closeFile(); c.cancel(); return }
            pump(fh)
        })
    }

    private func pump(_ fh: FileHandle) {
        let chunk = fh.readData(ofLength: 256 * 1024)
        if chunk.isEmpty {
            fh.closeFile()
            hub.noteSent()
            c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [self] _ in c.cancel() })
            return
        }
        c.send(content: chunk, completion: .contentProcessed { [self] err in
            if err != nil { fh.closeFile(); c.cancel() } else { pump(fh) }
        })
    }

    // ---------- receiving a song ----------
    private func upload(name: String, headers: [String: String], first: Data) {
        guard hub.allowReceive else { reply(403, "text/plain", "Receiving is switched off on this phone."); return }
        guard let len = Int(headers["content-length"] ?? ""), len > 0 else { reply(411, "text/plain", "Length required"); return }
        let clean = (name as NSString).lastPathComponent
        let ext = (clean as NSString).pathExtension.lowercased()
        guard Importer.audioExt.contains(ext) || Importer.videoExt.contains(ext) else {
            reply(415, "text/plain", "Only music and video files can be sent."); return
        }
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("vyrel-up-" + UUID().uuidString)
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: tmp) else { reply(400, "text/plain", "Could not save the file."); return }
        let head = first.prefix(len)
        fh.write(Data(head))
        body(fh, head.count, len, tmp, clean)
    }

    private func body(_ fh: FileHandle, _ got: Int, _ len: Int, _ tmp: URL, _ name: String) {
        if got >= len { finishUpload(fh, tmp, name); return }
        c.receive(minimumIncompleteLength: 1, maximumLength: min(262144, len - got)) { [self] d, _, done, err in
            var n = got
            if let d = d, !d.isEmpty { fh.write(d); n += d.count }
            if n >= len {
                finishUpload(fh, tmp, name)
            } else if err != nil || done {
                fh.closeFile()
                try? FileManager.default.removeItem(at: tmp)
                c.cancel()
            } else {
                body(fh, n, len, tmp, name)
            }
        }
    }

    private func finishUpload(_ fh: FileHandle, _ tmp: URL, _ name: String) {
        fh.closeFile()
        let ext = (name as NSString).pathExtension.lowercased()
        let stem = (name as NSString).deletingPathExtension
        let unique = Importer.uniqueName(stem, ext: ext)
        let dest = Store.libraryURL.appendingPathComponent(unique)
        do {
            try FileManager.default.moveItem(at: tmp, to: dest)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            reply(500, "text/plain", "Could not save the file.")
            return
        }
        hub.noteReceived(unique)
        reply(200, "text/plain", "OK")
    }
}

// ---------- the sharing server ----------
final class ShareServer: ObservableObject {
    @Published var running = false
    @Published var address = ""
    @Published var error = ""
    @Published var sentCount = 0
    @Published var received: [String] = []
    @Published var receivedSkipped = 0
    @Published var noFileCount = 0

    let queue = DispatchQueue(label: "vyrel.share")
    private(set) var token = ""
    private(set) var files: [SharedFile] = []
    private(set) var allowReceive = false
    private var listener: NWListener?
    private var store: Store?

    @MainActor
    func start(store: Store, tracks: [Track], receive: Bool) {
        stop()
        guard let ip = LocalNet.ipv4() else {
            error = "No Wi-Fi found. Join the same Wi-Fi as the other phone, or turn on Personal Hotspot here and connect the other phone to it."
            return
        }
        self.store = store
        var list: [SharedFile] = []
        var missing = 0
        for t in tracks {
            guard let u = store.fileURL(for: t) else { missing += 1; continue }
            let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value ?? 0
            list.append(SharedFile(id: t.id, name: u.lastPathComponent, title: t.title, artist: store.displayArtist(t), url: u, size: size))
        }
        files = list
        noFileCount = missing
        allowReceive = receive && store.isAdmin
        token = String((0..<6).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
        sentCount = 0
        received = []
        receivedSkipped = 0
        error = ""

        let params = NWParameters.tcp
        var l: NWListener?
        if let p = NWEndpoint.Port(rawValue: 8080) { l = try? NWListener(using: params, on: p) }
        if l == nil { l = try? NWListener(using: params) }
        guard let listener = l else { error = "Could not start sharing."; return }
        listener.service = NWListener.Service(name: "Vyrel", type: "_http._tcp")
        listener.newConnectionHandler = { [weak self] conn in
            guard let self = self else { conn.cancel(); return }
            ShareConn(conn, hub: self).start()
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                let port = listener?.port?.rawValue ?? 8080
                let url = "http://\(ip):\(port)/\(self.token)/"
                DispatchQueue.main.async { self.address = url; self.running = true; UIApplication.shared.isIdleTimerDisabled = true }
            case .failed(let e):
                DispatchQueue.main.async { self.error = "Sharing stopped: \(e.localizedDescription)"; self.stop() }
            default: break
            }
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        running = false
        address = ""
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func noteSent() {
        DispatchQueue.main.async { self.sentCount += 1 }
    }

    // a file arrived in the Vyrel Library folder: add it to the library
    func noteReceived(_ fileName: String) {
        Task { @MainActor in
            guard let store = self.store else { return }
            let t = await Importer.makeTrack(fileName: fileName)
            if store.addTrack(t) {
                self.received.append(t.title)
            } else {
                try? FileManager.default.removeItem(at: Store.libraryURL.appendingPathComponent(fileName))
                self.receivedSkipped += 1
            }
        }
    }

    // ---------- the page the other phone sees ----------
    private func esc(_ s: String) -> String {
        return s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func sizeText(_ b: Int64) -> String {
        return ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }

    func page() -> String {
        var rows = ""
        for f in files {
            let link = "f/\(f.id)/" + (f.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "song")
            rows += "<a class=\"song\" href=\"\(link)\" download><div><b>\(esc(f.title))</b><small>\(esc(f.artist)) &middot; \(sizeText(f.size))</small></div><span>Get</span></a>\n"
        }
        let songs = files.isEmpty ? "<p class=\"muted\">No songs are being shared right now.</p>"
            : "<button class=\"big\" onclick=\"all()\">Download all (\(files.count))</button>\n" + rows
        let send = allowReceive ? #"""
        <h2>Send to this phone</h2>
        <label class="big pick">Choose songs to send<input id="pick" type="file" accept="audio/*,video/mp4,.mp3,.m4a,.wav,.aac,.flac,.aif,.aiff,.caf,.mp4,.m4v,.mov" multiple hidden onchange="send(this.files)"></label>
        <div id="log"></div>
        """# : ""
        return #"""
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Vyrel Share</title>
        <style>
        body{margin:0;font-family:-apple-system,Roboto,Helvetica,Arial,sans-serif;background:#000;color:#fff;padding:18px;max-width:640px;margin:auto}
        h1{font-size:26px;margin:6px 0 2px}h1 i{color:#e5283b;font-style:normal}h2{font-size:18px;margin:26px 0 10px}
        .muted{color:#b3b3b3}.song{display:flex;align-items:center;justify-content:space-between;gap:12px;background:#121212;border-radius:12px;padding:12px 14px;margin:8px 0;color:#fff;text-decoration:none}
        .song div{min-width:0}.song b{display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.song small{color:#b3b3b3}
        .song span{background:#e5283b;border-radius:20px;padding:7px 16px;font-weight:700}
        .big{display:block;width:100%;box-sizing:border-box;text-align:center;background:#e5283b;color:#fff;border:0;border-radius:26px;padding:14px;font-size:16px;font-weight:700;margin:10px 0}
        .row{background:#121212;border-radius:10px;padding:10px 12px;margin:6px 0;font-size:14px}.bar{height:5px;background:#242424;border-radius:3px;margin-top:6px}.bar i{display:block;height:5px;width:0;background:#e5283b;border-radius:3px}
        </style></head><body>
        <h1><i>Vyrel</i> Share</h1><div class="muted">Music from a nearby phone</div>
        <h2>Songs to download</h2>
        \#(songs)
        \#(send)
        <script>
        function all(){var l=[].slice.call(document.querySelectorAll('a.song'));l.forEach(function(a,i){setTimeout(function(){a.click()},i*900)})}
        function up(f){return new Promise(function(res){
          var r=document.createElement('div');r.className='row';r.innerHTML='<span></span><div class="bar"><i></i></div>';
          r.firstChild.textContent=f.name;document.getElementById('log').appendChild(r);
          var x=new XMLHttpRequest();x.open('PUT','up?name='+encodeURIComponent(f.name));
          x.upload.onprogress=function(e){if(e.lengthComputable)r.querySelector('i').style.width=(e.loaded/e.total*100)+'%'};
          x.onload=function(){r.firstChild.textContent=f.name+(x.status==200?' - sent':' - '+x.responseText);if(x.status==200)r.querySelector('i').style.width='100%';res()};
          x.onerror=function(){r.firstChild.textContent=f.name+' - failed';res()};
          x.send(f)})}
        async function send(fs){for(var i=0;i<fs.length;i++){await up(fs[i])}}
        </script></body></html>
        """#
    }
}

// ---------- the screen ----------
struct ShareView: View {
    @EnvironmentObject var store: Store
    @StateObject private var server = ShareServer()
    @State private var selected: Set<Int> = []
    @State private var receive = true
    @State private var search = ""

    var body: some View {
        let list = store.tracks(for: .all, search: search).filter { !$0.fileName.isEmpty }
        List {
            if server.running {
                runningSection
            } else {
                startSection
                Section {
                    HStack {
                        Text("\(selected.count) selected").foregroundColor(Theme.muted)
                        Spacer()
                        Button("Select all") { selected = Set(list.map { $0.id }) }
                        Button("Clear") { selected = [] }.padding(.leading, 12)
                    }
                    .font(.footnote)
                    ForEach(list) { t in
                        Button {
                            if selected.contains(t.id) { selected.remove(t.id) } else { selected.insert(t.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected.contains(t.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(selected.contains(t.id) ? Theme.accent : Theme.muted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title).font(.system(size: 16, weight: .semibold)).foregroundColor(.primary).lineLimit(1)
                                    Text(store.displayArtist(t)).font(.system(size: 13)).foregroundColor(Theme.muted).lineLimit(1)
                                }
                                Spacer()
                            }
                        }
                    }
                } header: { Text("Songs to send") }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "Search your songs")
        .navigationTitle("Share")
        .onDisappear { server.stop() }
    }

    private var startSection: some View {
        Section {
            if store.isAdmin {
                Toggle("Let the other phone send songs to me", isOn: $receive).tint(Theme.accent)
            }
            Button {
                let chosen = store.tracks(for: .all).filter { selected.contains($0.id) }
                server.start(store: store, tracks: chosen, receive: receive)
            } label: { Label("Start sharing", systemImage: "antenna.radiowaves.left.and.right") }
                .buttonStyle(PillButtonStyle())
                .disabled(selected.isEmpty && !(receive && store.isAdmin))
                .listRowSeparator(.hidden)
            if !server.error.isEmpty { Text(server.error).font(.footnote).foregroundColor(Theme.accent) }
            Text("Works with Android phones and iPhones. The other phone does not need Vyrel: it just opens a link in its browser. Both phones must be on the same Wi-Fi, or one phone can turn on Personal Hotspot and the other joins it.")
                .font(.footnote).foregroundColor(Theme.muted)
        }
    }

    private var runningSection: some View {
        Group {
            Section {
                VStack(spacing: 12) {
                    if let img = LocalNet.qr(server.address) {
                        Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
                            .frame(width: 220, height: 220).padding(10).background(Color.white).cornerRadius(12)
                    }
                    Text("Scan this with the other phone's camera").font(.footnote).foregroundColor(Theme.muted)
                    Text(server.address).font(.system(size: 14, design: .monospaced)).textSelection(.enabled).multilineTextAlignment(.center)
                    ShareLink(item: server.address) { Label("Send the link", systemImage: "square.and.arrow.up") }
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
            } header: { Text("Sharing is on") } footer: {
                Text("Keep this screen open while songs move. If the page will not open on Android, turn off its mobile data and try again.")
            }
            Section("Progress") {
                Text("\(server.sentCount) song\(server.sentCount == 1 ? "" : "s") sent")
                if server.noFileCount > 0 {
                    Text("\(server.noFileCount) song\(server.noFileCount == 1 ? "" : "s") from the Music app cannot be shared.")
                        .font(.footnote).foregroundColor(Theme.muted)
                }
                if !server.received.isEmpty {
                    ForEach(Array(server.received.enumerated()), id: \.offset) { _, n in
                        Label(n, systemImage: "checkmark.circle.fill").font(.footnote)
                    }
                }
                if server.receivedSkipped > 0 {
                    Text("\(server.receivedSkipped) received song\(server.receivedSkipped == 1 ? " was" : "s were") already in your library.")
                        .font(.footnote).foregroundColor(Theme.muted)
                }
            }
            Section {
                Button(role: .destructive) { server.stop() } label: { Label("Stop sharing", systemImage: "stop.circle.fill") }
            }
        }
    }
}
