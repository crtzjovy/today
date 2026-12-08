import Foundation
import AVFoundation
import MediaPlayer
import SwiftUI

// Playback position lives in its own object so the 4x-per-second updates
// only redraw the views that show it (mini bar, now playing, lyrics),
// not every song row in every list.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var position: Double = 0
}

@MainActor
final class PlayerManager: ObservableObject {
    @Published var current: Track?
    @Published var queue: [Track] = []
    @Published var qIndex: Int = 0
    @Published var isPlaying = false
    let clock = PlaybackClock()
    var position: Double {
        get { return clock.position }
        set { clock.position = newValue }
    }
    @Published var duration: Double = 0
    @Published var shuffle = false
    @Published var repeatAll = false
    @Published var showNowPlaying = false
    @Published var message = ""

    let avPlayer = AVPlayer()
    private weak var store: Store?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?

    init() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setActive(true)
        setupRemoteCommands()
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            let secs = t.seconds
            Task { @MainActor in self?.tick(secs) }
        }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let typeValue = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optValue = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in self?.handleInterruption(typeValue, optValue) }
        }
    }

    func attach(_ store: Store) { self.store = store }

    private func handleInterruption(_ typeValue: UInt?, _ optValue: UInt?) {
        guard let tv = typeValue, let type = AVAudioSession.InterruptionType(rawValue: tv) else { return }
        if type == .began {
            isPlaying = false
        } else if type == .ended {
            let opts = AVAudioSession.InterruptionOptions(rawValue: optValue ?? 0)
            if opts.contains(.shouldResume) && current != nil { resume() }
        }
    }

    func play(_ tracks: [Track], startAt i: Int) {
        guard !tracks.isEmpty, i >= 0, i < tracks.count else { return }
        queue = tracks
        qIndex = i
        startCurrent()
    }

    func playPreview(title: String, artist: String, url: String, duration: Int = 30) {
        let t = Track(id: -1, title: title, artist: artist, durationSec: duration, remoteURL: url)
        queue = [t]
        qIndex = 0
        startCurrent()
    }

    private func resolveURL(_ t: Track) -> URL? {
        if !t.remoteURL.isEmpty { return URL(string: t.remoteURL) }
        if !t.fileName.isEmpty { return store?.fileURL(for: t) }
        if !t.mediaID.isEmpty { return MediaLib.assetURL(forID: t.mediaID) }
        return nil
    }

    private func startCurrent() {
        guard qIndex >= 0, qIndex < queue.count else { return }
        let t = queue[qIndex]
        guard let url = resolveURL(t) else {
            message = "\"\(t.title)\" cannot be found any more (the file was removed or is not on this phone)."
            if queue.count > 1 && qIndex + 1 < queue.count { qIndex += 1; startCurrent() } else { isPlaying = false }
            return
        }
        message = ""
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setActive(true)

        current = t
        position = 0
        duration = Double(t.durationSec)
        let item = AVPlayerItem(url: url)
        avPlayer.replaceCurrentItem(with: item)
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.trackEnded() }
        }
        avPlayer.play()
        isPlaying = true
        if t.id > 0 { store?.incPlays(t.id) }
        updateNowPlaying()
        requestLyricsIfNeeded(t)
    }

    private func trackEnded() {
        if queue.count == 1 && !repeatAll {
            isPlaying = false
            position = 0
            avPlayer.seek(to: .zero)
            updateNowPlaying()
            return
        }
        next(auto: true)
    }

    func toggle() {
        if current == nil { return }
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        avPlayer.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        if current == nil { return }
        avPlayer.play()
        isPlaying = true
        updateNowPlaying()
    }

    func next(auto: Bool = false) {
        if queue.isEmpty { return }
        if shuffle && queue.count > 1 {
            var n = qIndex
            while n == qIndex { n = Int.random(in: 0..<queue.count) }
            qIndex = n
        } else if qIndex + 1 < queue.count {
            qIndex += 1
        } else if repeatAll {
            qIndex = 0
        } else if auto {
            isPlaying = false
            avPlayer.pause()
            updateNowPlaying()
            return
        } else {
            return
        }
        startCurrent()
    }

    func previous() {
        if queue.isEmpty { return }
        if position > 3 { seek(0); return }
        if qIndex > 0 { qIndex -= 1 } else if repeatAll { qIndex = queue.count - 1 } else { seek(0); return }
        startCurrent()
    }

    func seek(_ seconds: Double) {
        let t = max(0, seconds)
        avPlayer.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        position = t
        updateNowPlaying()
    }

    func jump(to i: Int) {
        guard i >= 0, i < queue.count else { return }
        qIndex = i
        startCurrent()
    }

    func stop() {
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        current = nil
        queue = []
        isPlaying = false
        position = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func playNext(_ t: Track) {
        if queue.isEmpty || current == nil { play([t], startAt: 0); return }
        queue.insert(t, at: min(qIndex + 1, queue.count))
    }

    func addToQueue(_ t: Track) {
        if queue.isEmpty || current == nil { play([t], startAt: 0); return }
        queue.append(t)
    }

    func forget(_ id: Int) {
        if current?.id == id { stop() } else { queue.removeAll { $0.id == id } }
    }

    private func tick(_ s: Double) {
        if s.isFinite { position = s }
        if let it = avPlayer.currentItem {
            let d = it.duration.seconds
            if d.isFinite && d > 0 && abs(d - duration) > 0.5 { duration = d; updateNowPlaying() }
        }
        if current != nil && avPlayer.currentItem != nil {
            let playing = avPlayer.timeControlStatus != .paused
            if playing != isPlaying { isPlaying = playing }
        }
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.resume() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.toggle() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            if let ev = e as? MPChangePlaybackPositionCommandEvent {
                let p = ev.positionTime
                Task { @MainActor in self?.seek(p) }
            }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let t = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: store?.displayArtist(t) ?? t.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if !t.album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = t.album }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func requestLyricsIfNeeded(_ t: Track) {
        guard t.id > 0, t.lyrics.isEmpty, !t.lyricsTried, let store = store else { return }
        let id = t.id
        Task {
            let text = await LyricsService.fetchOnline(artist: t.artist, title: t.title, durSec: t.durationSec, strict: true)
            if text.isEmpty { store.markLyricsTried(id) } else { store.saveAutoLyrics(id, text) }
            if self.current?.id == id, !text.isEmpty { self.objectWillChange.send() }
        }
    }

    var currentIsVideo: Bool { return current?.isVideo ?? false }
}
