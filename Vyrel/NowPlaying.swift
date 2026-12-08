import SwiftUI
import AVKit

struct MiniPlayerBar: View {
    @EnvironmentObject var player: PlayerManager
    @EnvironmentObject var clock: PlaybackClock
    @EnvironmentObject var store: Store

    var body: some View {
        if let t = player.current {
            VStack(spacing: 0) {
                ProgressView(value: min(max(clock.position, 0), max(player.duration, 1)), total: max(player.duration, 1))
                    .progressViewStyle(.linear).tint(Theme.accent)
                HStack(spacing: 12) {
                    CoverView(seed: t.artist + t.title, size: 42, symbol: t.isVideo ? "film" : "music.note")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(store.displayArtist(t)).font(.system(size: 12)).foregroundColor(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 40, height: 40)
                    }
                    Button { player.next() } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 36, height: 40) }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .background(.regularMaterial)
            .contentShape(Rectangle())
            .onTapGesture { player.showNowPlaying = true }
        }
    }
}

struct NowPlayingView: View {
    @EnvironmentObject var player: PlayerManager
    @EnvironmentObject var clock: PlaybackClock
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var showLyrics = false
    @State private var dragging = false
    @State private var dragPos: Double = 0
    @State private var showQueue = false
    @State private var showPicker = false

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3.weight(.semibold)) }
                Spacer()
                Text("Now playing").font(.subheadline.weight(.semibold)).foregroundColor(Theme.muted)
                Spacer()
                Button { showQueue = true } label: { Image(systemName: "list.bullet").font(.title3) }
            }
            .padding(.top, 6)

            if let t = player.current {
                Group {
                    if showLyrics {
                        LyricsView(track: t)
                    } else if t.isVideo {
                        VideoPlayer(player: player.avPlayer)
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .frame(maxHeight: .infinity)
                    } else {
                        VStack {
                            Spacer(minLength: 0)
                            CoverView(seed: t.artist + t.title, size: 280, radius: 14)
                                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxHeight: .infinity)

                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.title).font(.system(size: 22, weight: .bold)).lineLimit(2)
                        Text(store.displayArtist(t)).font(.system(size: 16)).foregroundColor(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    if t.id > 0 {
                        Button { store.setFav(t.id, !store.isFav(t.id)) } label: {
                            Image(systemName: store.isFav(t.id) ? "heart.fill" : "heart").font(.title2)
                                .foregroundColor(store.isFav(t.id) ? Theme.accent : .primary)
                        }
                    }
                }

                VStack(spacing: 2) {
                    Slider(value: Binding(get: { dragging ? dragPos : min(clock.position, max(player.duration, 1)) },
                                          set: { dragPos = $0 }),
                           in: 0...max(player.duration, 1),
                           onEditingChanged: { editing in
                        if editing { dragging = true; dragPos = clock.position } else { player.seek(dragPos); dragging = false }
                    })
                    .tint(Theme.accent)
                    HStack {
                        Text(TextTools.mmss(dragging ? dragPos : clock.position))
                        Spacer()
                        Text(TextTools.mmss(player.duration))
                    }
                    .font(.caption).foregroundColor(Theme.muted)
                }

                HStack {
                    Button { player.shuffle.toggle() } label: {
                        Image(systemName: "shuffle").font(.title3).foregroundColor(player.shuffle ? Theme.accent : Theme.muted)
                    }
                    Spacer()
                    Button { player.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 28)) }
                    Spacer()
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 68))
                            .foregroundColor(Theme.accent)
                    }
                    Spacer()
                    Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 28)) }
                    Spacer()
                    Button { player.repeatAll.toggle() } label: {
                        Image(systemName: "repeat").font(.title3).foregroundColor(player.repeatAll ? Theme.accent : Theme.muted)
                    }
                }
                .buttonStyle(.plain)

                HStack(spacing: 34) {
                    Button { showLyrics.toggle() } label: {
                        Label("Lyrics", systemImage: showLyrics ? "text.quote" : "quote.bubble")
                            .font(.subheadline.weight(.semibold)).foregroundColor(showLyrics ? Theme.accent : .primary)
                    }
                    if t.id > 0 {
                        Button { showPicker = true } label: {
                            Label("Playlist", systemImage: "text.badge.plus").font(.subheadline.weight(.semibold))
                        }
                        if let u = store.fileURL(for: t) {
                            ShareLink(item: u) { Label("Share", systemImage: "square.and.arrow.up").font(.subheadline.weight(.semibold)) }
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.bottom, 4)

                if !player.message.isEmpty {
                    Text(player.message).font(.footnote).foregroundColor(Theme.accent).multilineTextAlignment(.center)
                }
            } else {
                Spacer()
                Text("Nothing is playing").foregroundColor(Theme.muted)
                Spacer()
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 10)
        .background(Theme.bg.ignoresSafeArea())
        .sheet(isPresented: $showQueue) { QueueView() }
        .sheet(isPresented: $showPicker) {
            if let t = player.current { PlaylistPicker(trackID: t.id) }
        }
    }
}

struct QueueView: View {
    @EnvironmentObject var player: PlayerManager
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.offset) { i, t in
                    HStack(spacing: 12) {
                        CoverView(seed: t.artist + t.title, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.system(size: 15, weight: .semibold))
                                .foregroundColor(i == player.qIndex ? Theme.accent : .primary).lineLimit(1)
                            Text(store.displayArtist(t)).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                        }
                        Spacer()
                        if i == player.qIndex { Image(systemName: "speaker.wave.2.fill").foregroundColor(Theme.accent) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { player.jump(to: i) }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Up next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
