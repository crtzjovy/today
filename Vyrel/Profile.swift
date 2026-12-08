import SwiftUI

struct ProfileView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: PlayerManager
    @EnvironmentObject var lyricsAuto: LyricsAuto
    @AppStorage("vyrel.dark") private var dark = true
    @State private var showDuplicates = false
    @State private var confirmSignOut = false

    var body: some View {
        let stats = store.userStats()
        let usage = store.usageMinutes(days: 7)
        List {
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Theme.accent).frame(width: 64, height: 64)
                        Text(String((store.currentUser?.username.first).map { String($0) } ?? "?").uppercased())
                            .font(.system(size: 28, weight: .bold)).foregroundColor(.white)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        let n = store.currentUser?.fullName.trimmed ?? ""
                        Text(n.isEmpty ? (store.currentUser?.username ?? "") : n).font(.system(size: 20, weight: .bold))
                        Text("@\(store.currentUser?.username ?? "")  \(store.isAdmin ? "Admin" : "Listener")")
                            .font(.footnote).foregroundColor(Theme.muted)
                    }
                }
                HStack {
                    stat("\(stats.songs)", "songs")
                    stat("\(stats.playlists)", "playlists")
                    stat("\(stats.favorites)", "favorites")
                }
            }

            Section("Time in Vyrel (last 7 days)") {
                let maxV = max(usage.max() ?? 1, 1)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(0..<usage.count, id: \.self) { i in
                        VStack(spacing: 4) {
                            Text("\(usage[i])").font(.system(size: 10)).foregroundColor(Theme.muted)
                            Capsule().fill(i == usage.count - 1 ? Theme.accent : Theme.raised)
                                .frame(height: max(4, CGFloat(usage[i]) / CGFloat(maxV) * 70))
                            Text(dayLabel(daysAgo: usage.count - 1 - i)).font(.system(size: 10)).foregroundColor(Theme.muted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 110, alignment: .bottom)
                Text("Total: \(store.usageTotalMinutes()) minutes (numbers above are minutes per day)").font(.footnote).foregroundColor(Theme.muted)
            }

            Section("Settings") {
                Toggle("Dark mode", isOn: $dark).tint(Theme.accent)
                Button { lyricsAuto.run(store: store) } label: {
                    Label(lyricsAuto.running ? "Finding lyrics \(lyricsAuto.done)/\(lyricsAuto.total)..." : "Find lyrics for all songs",
                          systemImage: "text.quote")
                }
                .disabled(lyricsAuto.running)
                if lyricsAuto.running { Button("Stop", role: .destructive) { lyricsAuto.cancel() } }
                else if lyricsAuto.total > 0 { Text("Last run: lyrics found for \(lyricsAuto.found) of \(lyricsAuto.total) songs.").font(.footnote).foregroundColor(Theme.muted) }
            }

            if store.isAdmin {
                Section("Admin") {
                    Button { showDuplicates = true } label: { Label("Find and merge duplicate songs", systemImage: "square.on.square") }
                    Text("\(store.userCount) account\(store.userCount == 1 ? "" : "s") on this phone").font(.footnote).foregroundColor(Theme.muted)
                    Text("Tip: copy songs into the \"Vyrel Library\" folder with the Files app, then use + > Scan in Library.")
                        .font(.footnote).foregroundColor(Theme.muted)
                }
            }

            Section {
                Button(role: .destructive) { confirmSignOut = true } label: { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Profile")
        .sheet(isPresented: $showDuplicates) { DuplicatesView() }
        .confirmationDialog("Sign out of Vyrel?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                player.stop()
                store.signOut()
            }
        }
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.system(size: 22, weight: .bold))
            Text(l).font(.caption).foregroundColor(Theme.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private func dayLabel(daysAgo: Int) -> String {
        let d = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f.string(from: d)
    }
}

struct DuplicatesView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: PlayerManager
    @Environment(\.dismiss) private var dismiss
    @State private var groups: [[Track]] = []
    @State private var result = ""

    var body: some View {
        NavigationStack {
            List {
                if groups.isEmpty { Text(result.isEmpty ? "No duplicate songs found." : result).foregroundColor(Theme.muted) }
                ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                    Section {
                        ForEach(g) { t in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title).font(.system(size: 15, weight: .semibold))
                                Text("\(t.artist)  \(TextTools.mmss(Double(t.durationSec)))  played \(t.playCount)x  \(t.fileName.isEmpty ? "Music app" : "file")")
                                    .font(.caption).foregroundColor(Theme.muted)
                            }
                        }
                    }
                }
                if !groups.isEmpty {
                    Section {
                        Button("Merge all (keeps one song per group)", role: .destructive) {
                            for g in groups { for t in g { player.forget(t.id) } }
                            let n = store.mergeDuplicates(groups)
                            result = "\(n) duplicate song\(n == 1 ? "" : "s") removed."
                            groups = store.duplicateGroups()
                        }
                    } footer: { Text("Favorites, playlists and play counts are moved to the song that is kept.") }
                }
            }
            .navigationTitle("Duplicates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { groups = store.duplicateGroups() }
        }
    }
}
