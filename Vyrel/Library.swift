import SwiftUI
import UniformTypeIdentifiers

// ---------- one song in a list ----------
struct TrackRow: View {
    let track: Track
    let list: [Track]
    let index: Int
    var playlistID: Int? = nil

    @EnvironmentObject var store: Store
    @EnvironmentObject var player: PlayerManager
    @State private var showPicker = false
    @State private var confirmDelete = false

    private var isCurrent: Bool { return player.current?.id == track.id }

    var body: some View {
        HStack(spacing: 12) {
            CoverView(seed: track.artist + track.title, size: 46, symbol: track.isVideo ? "film" : "music.note")
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isCurrent ? Theme.accent : .primary).lineLimit(1)
                Text(store.displayArtist(track)).font(.system(size: 13)).foregroundColor(Theme.muted).lineLimit(1)
            }
            Spacer()
            if isCurrent && player.isPlaying { Image(systemName: "speaker.wave.2.fill").foregroundColor(Theme.accent).font(.footnote) }
            Button { store.setFav(track.id, !store.isFav(track.id)) } label: {
                Image(systemName: store.isFav(track.id) ? "heart.fill" : "heart")
                    .foregroundColor(store.isFav(track.id) ? Theme.accent : Theme.muted)
            }
            .buttonStyle(.plain)
            Menu {
                Button { player.playNext(track) } label: { Label("Play next", systemImage: "text.insert") }
                Button { player.addToQueue(track) } label: { Label("Add to queue", systemImage: "text.append") }
                Button { showPicker = true } label: { Label("Add to playlist", systemImage: "text.badge.plus") }
                if let pid = playlistID {
                    Button { store.removeFromPlaylist(pid, track.id) } label: { Label("Remove from this playlist", systemImage: "minus.circle") }
                }
                if let u = store.fileURL(for: track) {
                    ShareLink(item: u) { Label("Share", systemImage: "square.and.arrow.up") }
                }
                if store.isAdmin {
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete from library", systemImage: "trash") }
                }
            } label: {
                Image(systemName: "ellipsis").foregroundColor(Theme.muted).frame(width: 30, height: 30)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { player.play(list, startAt: index) }
        .sheet(isPresented: $showPicker) { PlaylistPicker(trackID: track.id) }
        .confirmationDialog("Delete \"\(track.title)\" from the library?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                player.forget(track.id)
                store.deleteTrack(track.id)
            }
        }
    }
}

// ---------- add to playlist ----------
struct PlaylistPicker: View {
    let trackID: Int
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("New playlist") {
                    HStack {
                        TextField("Playlist name", text: $newName)
                        Button("Create") {
                            let id = store.createPlaylist(newName)
                            store.addToPlaylist(id, trackID)
                            dismiss()
                        }
                        .disabled(newName.trimmed.isEmpty)
                    }
                }
                Section("Your playlists") {
                    if store.playlists.isEmpty { Text("No playlists yet.").foregroundColor(Theme.muted) }
                    ForEach(store.playlists) { p in
                        Button {
                            store.addToPlaylist(p.id, trackID)
                            dismiss()
                        } label: {
                            HStack {
                                Text(p.name).foregroundColor(.primary)
                                Spacer()
                                if p.trackIDs.contains(trackID) { Image(systemName: "checkmark").foregroundColor(Theme.accent) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// ---------- a list of songs (all, favourites, top, recent, playlist, genre) ----------
struct SongListView: View {
    let kind: LibKind
    let title: String

    @EnvironmentObject var store: Store
    @EnvironmentObject var player: PlayerManager
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false

    private var playlistID: Int? {
        if case .playlist(let id) = kind { return id }
        return nil
    }

    var body: some View {
        let list = store.tracks(for: kind, search: search)
        List {
            if !list.isEmpty {
                HStack(spacing: 12) {
                    Button { player.shuffle = false; player.play(list, startAt: 0) } label: { Label("Play", systemImage: "play.fill") }
                        .buttonStyle(PillButtonStyle())
                    Button { player.shuffle = true; player.play(list, startAt: Int.random(in: 0..<list.count)) } label: { Label("Shuffle", systemImage: "shuffle") }
                        .buttonStyle(PillButtonStyle(filled: false))
                }
                .listRowSeparator(.hidden)
            }
            if list.isEmpty {
                Text(search.isEmpty ? "No songs here yet." : "No songs match your search.")
                    .foregroundColor(Theme.muted).frame(maxWidth: .infinity).padding(.vertical, 30)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                TrackRow(track: t, list: list, index: i, playlistID: playlistID)
            }
        }
        .listStyle(.plain)
        .searchable(text: $search, prompt: "Search songs")
        .navigationTitle(title)
        .toolbar {
            if let pid = playlistID {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Rename") { newName = title; renaming = true }
                        Button("Delete playlist", role: .destructive) { confirmDelete = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .alert("Rename playlist", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { if let pid = playlistID, !newName.trimmed.isEmpty { store.renamePlaylist(pid, newName) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this playlist?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let pid = playlistID { store.deletePlaylist(pid) }
                dismiss()
            }
        }
    }
}

// ---------- artists ----------
struct ArtistListView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var images: ArtistImages
    @State private var search = ""

    var body: some View {
        let all = store.artists()
        let list = search.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(search) }
        List {
            ForEach(list) { a in
                NavigationLink(destination: ArtistDetailView(name: a.name)) {
                    HStack(spacing: 12) {
                        ArtistAvatar(name: a.name, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text("\(a.count) song\(a.count == 1 ? "" : "s")").font(.caption).foregroundColor(Theme.muted)
                        }
                        if store.isFollowing(a.name) { Spacer(); Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.accent) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $search, prompt: "Search artists")
        .navigationTitle("Artists")
        .onAppear { images.fetchMissing(all.map { $0.name }) }
    }
}

struct ArtistDetailView: View {
    let name: String
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: PlayerManager

    var body: some View {
        let list = store.tracks(for: .artist(name))
        List {
            VStack(spacing: 10) {
                ArtistAvatar(name: name, size: 130)
                Text(name).font(.system(size: 26, weight: .heavy)).multilineTextAlignment(.center)
                Text("\(list.count) song\(list.count == 1 ? "" : "s")").font(.subheadline).foregroundColor(Theme.muted)
                HStack(spacing: 12) {
                    Button { player.shuffle = false; if !list.isEmpty { player.play(list, startAt: 0) } } label: { Label("Play", systemImage: "play.fill") }
                        .buttonStyle(PillButtonStyle())
                    Button {
                        store.setFollowing(name, !store.isFollowing(name))
                    } label: {
                        Text(store.isFollowing(name) ? "Following" : "Follow")
                    }
                    .buttonStyle(PillButtonStyle(filled: false))
                }
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                TrackRow(track: t, list: list, index: i)
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// ---------- music styles ----------
struct GenreListView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let g = store.genres()
        List {
            if g.isEmpty {
                Text("Styles appear here once your songs have been grouped (needs the genre tag or an internet connection).")
                    .foregroundColor(Theme.muted)
            }
            ForEach(g) { x in
                NavigationLink(destination: SongListView(kind: .genre(x.name), title: x.name)) {
                    HStack(spacing: 12) {
                        CoverView(seed: x.name, size: 46, symbol: "square.stack.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(x.name).font(.system(size: 16, weight: .semibold))
                            Text("\(x.count) song\(x.count == 1 ? "" : "s")").font(.caption).foregroundColor(Theme.muted)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Styles")
    }
}

// ---------- library home ----------
struct LibraryHomeView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: PlayerManager
    @EnvironmentObject var images: ArtistImages
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var lyricsAuto: LyricsAuto

    @State private var showImporter = false
    @State private var info: String? = nil
    @State private var busy = false
    @State private var newPlaylist = false
    @State private var newName = ""
    @State private var search = ""

    var body: some View {
        let stats = store.userStats()
        List {
            if !search.isEmpty {
                let found = store.tracks(for: .all, search: search)
                if found.isEmpty { Text("No songs match your search.").foregroundColor(Theme.muted) }
                ForEach(Array(found.enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t, list: found, index: i)
                }
            } else {
                Section {
                    link("All songs", "music.note.list", .all, "\(stats.songs)")
                    link("Favorites", "heart.fill", .fav, "\(stats.favorites)")
                    link("Top played", "chart.bar.fill", .top, "")
                    link("Recently added", "clock.fill", .recent, "")
                    NavigationLink(destination: ArtistListView()) {
                        row("Artists", "person.2.fill", "\(store.artists().count)")
                    }
                    NavigationLink(destination: GenreListView()) {
                        row("Styles", "square.stack.fill", "\(store.genres().count)")
                    }
                    NavigationLink(destination: DownloadsView()) {
                        row("Downloads", "arrow.down.circle.fill", downloads.activeCount > 0 ? "\(downloads.activeCount) active" : "")
                    }
                    NavigationLink(destination: ShareView()) {
                        row("Share to phone", "antenna.radiowaves.left.and.right", "")
                    }
                }
                Section {
                    ForEach(store.playlists) { p in
                        NavigationLink(destination: SongListView(kind: .playlist(p.id), title: p.name)) {
                            HStack(spacing: 12) {
                                CoverView(seed: p.name, size: 42, symbol: "music.note.list")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(.system(size: 16, weight: .semibold))
                                    Text("\(p.trackIDs.count) songs").font(.caption).foregroundColor(Theme.muted)
                                }
                            }
                        }
                    }
                    Button { newName = ""; newPlaylist = true } label: { Label("New playlist", systemImage: "plus.circle.fill") }
                } header: { Text("Playlists") }

                if stats.songs == 0 {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "music.note").font(.system(size: 38)).foregroundColor(Theme.muted)
                            Text("Your library is empty").font(.headline)
                            Text(store.isAdmin
                                 ? "Use the + button to import songs from the Files app or from the Music app, or download free music from Explore."
                                 : "Only the admin account can add songs to the library.")
                                .font(.footnote).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 20)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "Search your songs")
        .navigationTitle("Library")
        .toolbar {
            if store.isAdmin {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showImporter = true } label: { Label("Import from Files", systemImage: "folder") }
                        Button { importMusicApp() } label: { Label("Import from Music app", systemImage: "music.note") }
                        Button { scanFolder() } label: { Label("Scan Vyrel Library folder", systemImage: "arrow.triangle.2.circlepath") }
                    } label: {
                        if busy { ProgressView() } else { Image(systemName: "plus.circle.fill") }
                    }
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio, .movie, .mpeg4Audio, .mp3], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { runImport(urls) }
        }
        .alert("Library", isPresented: Binding(get: { info != nil }, set: { if !$0 { info = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(info ?? "") }
        .alert("New playlist", isPresented: $newPlaylist) {
            TextField("Name", text: $newName)
            Button("Create") { store.createPlaylist(newName) }
            Button("Cancel", role: .cancel) {}
        }
        .task { await background() }
    }

    private func row(_ title: String, _ icon: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundColor(Theme.accent).frame(width: 28)
            Text(title).font(.system(size: 16, weight: .semibold))
            Spacer()
            Text(detail).font(.footnote).foregroundColor(Theme.muted)
        }
    }

    private func link(_ title: String, _ icon: String, _ kind: LibKind, _ detail: String) -> some View {
        NavigationLink(destination: SongListView(kind: kind, title: title)) { row(title, icon, detail) }
    }

    private func runImport(_ urls: [URL]) {
        busy = true
        Task {
            let r = await Importer.importFiles(urls, store: store)
            busy = false
            info = "\(r.added) song\(r.added == 1 ? "" : "s") added" + (r.skipped > 0 ? ", \(r.skipped) skipped (duplicates or not music)" : "") + "."
            await background()
        }
    }

    private func importMusicApp() {
        busy = true
        Task {
            let r = await Importer.importMusicApp(store: store)
            busy = false
            if r.denied {
                info = "Vyrel is not allowed to read the Music app. Allow it in Settings > Vyrel > Media & Apple Music."
            } else {
                info = "\(r.added) song\(r.added == 1 ? "" : "s") added from the Music app" + (r.skipped > 0 ? ", \(r.skipped) skipped (not downloaded, protected or duplicates)" : "") + "."
            }
            await background()
        }
    }

    private func scanFolder() {
        busy = true
        Task {
            let n = await Importer.scanLibraryFolder(store: store)
            busy = false
            info = n == 0 ? "No new songs found in the Vyrel Library folder." : "\(n) new song\(n == 1 ? "" : "s") found and added."
            await background()
        }
    }

    // picks up new files, groups songs by style and fetches artist pictures
    private func background() async {
        if store.isAdmin { _ = await Importer.scanLibraryFolder(store: store) }
        store.classifyByTags()
        images.fetchMissing(store.artists().map { $0.name })
        for a in store.pendingGenreArtists() {
            let c = await GenreTools.lookupArtist(a)
            if c.isEmpty { break }
            store.setCategoryForArtist(a, c)
        }
    }
}
