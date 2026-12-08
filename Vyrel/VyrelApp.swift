import SwiftUI

@main
struct VyrelApp: App {
    @StateObject private var store = Store()
    @StateObject private var player = PlayerManager()
    @StateObject private var downloads = DownloadManager()
    @StateObject private var listen = ListenManager()
    @StateObject private var images = ArtistImages()
    @StateObject private var lyricsAuto = LyricsAuto()
    @AppStorage("vyrel.dark") private var dark = true
    @Environment(\.scenePhase) private var phase
    private let minute = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(player.clock)
                .environmentObject(downloads)
                .environmentObject(listen)
                .environmentObject(images)
                .environmentObject(lyricsAuto)
                .tint(Theme.accent)
                .preferredColorScheme(dark ? .dark : .light)
                .onAppear {
                    player.attach(store)
                    listen.attach(store)
                }
                .onReceive(minute) { _ in
                    if phase == .active { store.touchSession() }
                }
                .onChange(of: phase) { _, p in
                    if p == .background || p == .inactive { store.touchSession() }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Group {
            if store.currentUser == nil {
                LoginView()
            } else if store.showWelcome {
                WelcomeView()
            } else {
                MainTabs()
            }
        }
        .animation(.default, value: store.currentUser?.id)
        .animation(.default, value: store.showWelcome)
    }
}

struct MainTabs: View {
    @EnvironmentObject var player: PlayerManager

    var body: some View {
        TabView {
            NavigationStack { LibraryHomeView() }
                .miniPlayerInset()
                .tabItem { Label("Library", systemImage: "music.note.house.fill") }
            NavigationStack { TrendingView() }
                .miniPlayerInset()
                .tabItem { Label("Trending", systemImage: "flame.fill") }
            NavigationStack { ExploreView() }
                .miniPlayerInset()
                .tabItem { Label("Explore", systemImage: "magnifyingglass") }
            NavigationStack { ListenView() }
                .miniPlayerInset()
                .tabItem { Label("Listen", systemImage: "mic.fill") }
            NavigationStack { ProfileView() }
                .miniPlayerInset()
                .tabItem { Label("Profile", systemImage: "person.crop.circle.fill") }
        }
        .sheet(isPresented: $player.showNowPlaying) { NowPlayingView() }
    }
}

extension View {
    func miniPlayerInset() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }
}
