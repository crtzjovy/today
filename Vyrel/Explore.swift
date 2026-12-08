import SwiftUI

struct ExploreView: View {
    @State private var query = ""
    @State private var go: String? = nil
    @State private var recent: [String] = OnlineMusic.loadRecent()

    var body: some View {
        List {
            Section {
                NavigationLink(destination: FreeMusicView()) {
                    HStack(spacing: 12) {
                        CoverView(seed: "free", size: 44, symbol: "gift.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Free music by style").font(.system(size: 16, weight: .semibold))
                            Text("Creative Commons and public-domain songs").font(.caption).foregroundColor(Theme.muted)
                        }
                    }
                }
                NavigationLink(destination: DownloadsView()) {
                    HStack(spacing: 12) {
                        CoverView(seed: "dl", size: 44, symbol: "arrow.down.circle.fill")
                        Text("Downloads").font(.system(size: 16, weight: .semibold))
                    }
                }
            }
            if !recent.isEmpty {
                Section {
                    ForEach(recent, id: \.self) { r in
                        Button { go = r } label: { Label(r, systemImage: "clock.arrow.circlepath").foregroundColor(.primary) }
                            .swipeActions { Button(role: .destructive) { OnlineMusic.removeRecent(r); recent = OnlineMusic.loadRecent() } label: { Label("Remove", systemImage: "trash") } }
                    }
                } header: {
                    HStack {
                        Text("Recent searches")
                        Spacer()
                        Button("Clear") { OnlineMusic.clearRecent(); recent = [] }.font(.caption)
                    }
                }
            }
            Section {
                Text("Search finds free, legal music (Internet Archive). Commercial songs are not downloaded - use Trending to hear previews.")
                    .font(.footnote).foregroundColor(Theme.muted)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Explore")
        .searchable(text: $query, prompt: "Search free music")
        .onSubmit(of: .search) {
            let q = query.trimmed
            if !q.isEmpty { go = q }
        }
        .navigationDestination(item: $go) { q in OnlineSearchView(initialQuery: q) }
        .onAppear { recent = OnlineMusic.loadRecent() }
    }
}

struct OnlineSearchView: View {
    let initialQuery: String

    @EnvironmentObject var store: Store
    @EnvironmentObject var downloads: DownloadManager
    @State private var query = ""
    @State private var results: [OnlineItem] = []
    @State private var loading = false
    @State private var error = ""
    @State private var searched = false

    var body: some View {
        List {
            if loading { HStack { ProgressView(); Text("Searching...").foregroundColor(Theme.muted) } }
            if !error.isEmpty { Text(error).foregroundColor(Theme.accent) }
            if searched && !loading && results.isEmpty && error.isEmpty {
                Text("Nothing free was found for \"\(query)\". Try fewer words or another spelling.").foregroundColor(Theme.muted)
            }
            if !store.isAdmin && !results.isEmpty {
                Text("Only the admin account can download music into the library.").font(.footnote).foregroundColor(Theme.muted)
            }
            ForEach(results) { r in
                HStack(spacing: 12) {
                    CoverView(seed: r.creator + r.title, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title.isEmpty ? r.id : r.title).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                        Text("\(r.creator)  \(r.license)").font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    if store.isAdmin {
                        Button { downloads.enqueueItem(r, store: store) } label: {
                            Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundColor(Theme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Artist or song")
        .onSubmit(of: .search) { Task { await run() } }
        .task {
            if !initialQuery.isEmpty && query.isEmpty {
                query = initialQuery
                await run()
            }
        }
    }

    private func run() async {
        let q = query.trimmed
        if q.isEmpty { return }
        OnlineMusic.saveRecent(q)
        loading = true
        error = ""
        searched = true
        do {
            results = try await OnlineMusic.search(q)
        } catch {
            results = []
            self.error = Net.friendlyError(error)
        }
        loading = false
    }
}

struct FreeMusicView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var player: PlayerManager
    @State private var index = 0
    @State private var entries: [FreeEntry] = []
    @State private var loading = false
    @State private var error = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(0..<FreeMusicData.genres.count, id: \.self) { i in
                        Button { index = i } label: {
                            Text(FreeMusicData.genres[i].name)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Capsule().fill(i == index ? Theme.accent : Theme.raised))
                                .foregroundColor(i == index ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            List {
                if loading { HStack { ProgressView(); Text("Loading...").foregroundColor(Theme.muted) } }
                if !error.isEmpty { Text(error).foregroundColor(Theme.accent) }
                if !store.isAdmin { Text("Only the admin account can download music into the library.").font(.footnote).foregroundColor(Theme.muted) }
                ForEach(entries) { e in
                    HStack(spacing: 12) {
                        CoverView(seed: e.artist + e.title, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                            Text("\(e.artist)  \(e.license)").font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                            Text(e.source).font(.caption2).foregroundColor(Theme.muted)
                        }
                        Spacer()
                        if !e.url.isEmpty {
                            Button { player.playPreview(title: e.title, artist: e.artist, url: e.url, duration: 0) } label: {
                                Image(systemName: "play.circle").font(.title2).foregroundColor(Theme.muted)
                            }
                            .buttonStyle(.plain)
                        }
                        if store.isAdmin {
                            Button { download(e) } label: {
                                Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundColor(Theme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
        .navigationTitle("Free music")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: index) { await load() }
    }

    private func load() async {
        loading = true
        error = ""
        entries = []
        do {
            entries = try await FreeMusicData.load(index)
        } catch {
            self.error = Net.friendlyError(error)
        }
        loading = false
    }

    private func download(_ e: FreeEntry) {
        if let item = e.item {
            downloads.enqueueItem(item, store: store)
        } else if !e.url.isEmpty {
            downloads.enqueueFile(title: e.title, creator: e.artist, url: e.url, store: store)
        }
    }
}
