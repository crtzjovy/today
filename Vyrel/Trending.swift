import SwiftUI

struct TrendingView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: PlayerManager
    @EnvironmentObject var downloads: DownloadManager

    @AppStorage("vyrel.country") private var country = "world"
    @State private var songs: [TrendSong] = []
    @State private var note = ""
    @State private var loading = false
    @State private var error = ""
    @State private var rowMessage = ""
    @State private var picks: [FreePick] = []
    @State private var picksNote = ""
    @State private var picksLoading = false

    private var countryName: String { return TrendingData.countries.first(where: { $0.code == country })?.name ?? "Worldwide" }

    var body: some View {
        List {
            Section {
                if loading && songs.isEmpty {
                    HStack { ProgressView(); Text("Loading the chart...").foregroundColor(Theme.muted) }
                }
                if !error.isEmpty { Text(error).foregroundColor(Theme.accent) }
                if !note.isEmpty { Text(note).font(.footnote).foregroundColor(Theme.muted) }
                if !rowMessage.isEmpty { Text(rowMessage).font(.footnote).foregroundColor(Theme.accent) }
                ForEach(songs) { s in
                    HStack(spacing: 12) {
                        Text("\(s.rank)").font(.system(size: 16, weight: .bold)).foregroundColor(Theme.muted).frame(width: 26)
                        CoverView(seed: s.artist + s.title, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text(s.artist).font(.system(size: 13)).foregroundColor(Theme.muted).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "play.circle").font(.title3).foregroundColor(Theme.accent)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { preview(s) }
                }
            } header: {
                Text("Top songs - \(countryName)")
            } footer: {
                Text("Tap a song to hear a 30-second preview.")
            }

            Section {
                if picksLoading && picks.isEmpty {
                    HStack { ProgressView(); Text("Finding free music...").foregroundColor(Theme.muted) }
                }
                ForEach(picks) { p in
                    HStack(spacing: 12) {
                        CoverView(seed: p.artist, size: 44, symbol: "gift.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.item.title.isEmpty ? p.item.id : p.item.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text("\(p.artist)  \(p.item.license)").font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                        }
                        Spacer()
                        if store.isAdmin {
                            Button { downloads.enqueueItem(p.item, store: store) } label: {
                                Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundColor(Theme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } header: {
                Text("Free for you")
            } footer: {
                Text(store.isAdmin ? picksNote : "Only the admin account can download music into the library.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Trending")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Country", selection: $country) {
                        ForEach(TrendingData.countries, id: \.code) { c in Text(c.name).tag(c.code) }
                    }
                } label: { Label(countryName, systemImage: "globe") }
            }
        }
        .refreshable { await loadChart(); await loadPicks() }
        .task(id: country) { await loadChart() }
        .task { if picks.isEmpty { await loadPicks() } }
    }

    private func loadChart() async {
        loading = true
        error = ""
        do {
            let r = try await TrendingData.chartFor(country)
            songs = r.songs
            note = r.note
        } catch {
            self.error = Net.friendlyError(error)
        }
        loading = false
    }

    private func loadPicks() async {
        picksLoading = true
        let r = await TrendingData.freePicks(libraryGenres: store.genres().map { $0.name }, libraryArtists: store.artists().map { $0.name })
        picks = r.picks
        picksNote = r.note
        picksLoading = false
    }

    private func preview(_ s: TrendSong) {
        rowMessage = ""
        Task {
            var url = s.preview
            if url.isEmpty { url = await TrendingData.findPreview(artist: s.artist, title: s.title) }
            if url.isEmpty { rowMessage = "No preview found for \"\(s.title)\"." } else { player.playPreview(title: s.title, artist: s.artist, url: url) }
        }
    }
}
