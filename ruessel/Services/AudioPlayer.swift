import Foundation
import AVFoundation
import MediaPlayer
import Observation
import SwiftData
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Plays downloaded podcast episodes and remembers the position of each episode.
@Observable
final class AudioPlayer {
    static let rates: [Float] = [1, 1.25, 1.5, 2]
    static let skipBackward: Double = 15
    static let skipForward: Double = 30
    /// Positions are written back at least this often during playback (seconds).
    private static let saveInterval: Double = 10

    private(set) var current: Episode?
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    var rate: Float = UserDefaults.standard.object(forKey: "podcastRate") as? Float ?? 1 {
        didSet {
            UserDefaults.standard.set(rate, forKey: "podcastRate")
            player.defaultRate = rate
            if isPlaying { player.rate = rate }
            updateNowPlaying()
        }
    }

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var rateObservation: NSKeyValueObservation?
    @ObservationIgnored private var lastSavedTime: Double = 0
    @ObservationIgnored private var artwork: MPMediaItemArtwork?

    init(context: ModelContext) {
        self.context = context
        player.defaultRate = rate
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 10),
                                                      queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        // Notices pauses we did not initiate (interruptions, headphones unplugged, AirPods removed).
        rateObservation = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor [weak self] in self?.playbackStateChanged(playing: playing) }
        }
        setUpRemoteCommands()
    }

    func isCurrent(_ episode: Episode) -> Bool {
        current?.key == episode.key
    }

    // MARK: Controls

    /// Starts (or resumes) an episode at its saved position.
    func play(_ episode: Episode) {
        if isCurrent(episode) {
            resume()
            return
        }
        guard let fileName = episode.localFileName else { return }
        savePosition()

        let item = AVPlayerItem(url: EpisodeFiles.url(for: fileName))
        player.replaceCurrentItem(with: item)
        current = episode
        duration = episode.duration ?? 0
        observeEnd(of: item)
        loadDuration(of: item, for: episode)
        loadArtwork(for: episode)

        // Finished episodes (or ones within the last seconds) start over.
        var start = episode.isPlayed ? 0 : episode.position
        if duration > 0, start >= duration - 5 { start = 0 }
        if episode.isPlayed { context.updateState(of: episode, position: 0, played: false) }
        currentTime = start
        lastSavedTime = start
        player.seek(to: CMTime(seconds: start, preferredTimescale: 600))
        resume()
    }

    func resume() {
        guard current != nil else { return }
        activateAudioSession()
        player.playImmediately(atRate: rate)
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        savePosition()
        updateNowPlaying()
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func skip(by seconds: Double) {
        seek(to: currentTime + seconds)
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : seconds
        let target = min(max(seconds, 0), upper)
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        savePosition()
        updateNowPlaying()
    }

    /// Stops playback entirely, remembering the position.
    func stop() {
        pause()
        player.replaceCurrentItem(with: nil)
        current = nil
        currentTime = 0
        duration = 0
        artwork = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Writes the current position into the episode and its synced state.
    func savePosition() {
        guard let current, current.modelContext != nil else { return }
        lastSavedTime = currentTime
        context.updateState(of: current, position: currentTime)
        try? context.save()
    }

    // MARK: Internals

    private func tick(_ seconds: Double) {
        guard current != nil, seconds.isFinite else { return }
        currentTime = seconds
        if abs(seconds - lastSavedTime) >= Self.saveInterval {
            savePosition()
        }
    }

    private func playbackStateChanged(playing: Bool) {
        guard current != nil, playing != isPlaying else { return }
        isPlaying = playing
        if !playing { savePosition() }
        updateNowPlaying()
    }

    private func observeEnd(of item: AVPlayerItem) {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.didFinish() }
        }
    }

    private func didFinish() {
        guard let current else { return }
        context.updateState(of: current, played: true)
        try? context.save()
        stop()
    }

    /// Feeds sometimes announce wrong durations; prefer the real one from the file.
    private func loadDuration(of item: AVPlayerItem, for episode: Episode) {
        Task {
            guard let time = try? await item.asset.load(.duration), time.seconds.isFinite, time.seconds > 0,
                  isCurrent(episode) else { return }
            duration = time.seconds
            if episode.duration.map({ abs($0 - time.seconds) > 1 }) ?? true {
                episode.duration = time.seconds
                try? context.save()
            }
            updateNowPlaying()
        }
    }

    private func activateAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
        try? session.setActive(true)
        #endif
    }

    // MARK: Lock screen / Control Center

    private func updateNowPlaying() {
        guard let current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: current.title,
            MPMediaItemPropertyArtist: current.feedTitle,
            MPMediaItemPropertyAlbumTitle: current.feedTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        #endif
    }

    private func loadArtwork(for episode: Episode) {
        artwork = nil
        guard let string = episode.imageURL, let url = URL(string: string) else { return }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let artwork = Self.makeArtwork(data), isCurrent(episode) else { return }
            self.artwork = artwork
            updateNowPlaying()
        }
    }

    private nonisolated static func makeArtwork(_ data: Data) -> MPMediaItemArtwork? {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        #else
        guard let image = NSImage(data: data) else { return nil }
        nonisolated(unsafe) let unsafeImage = image
        return MPMediaItemArtwork(boundsSize: image.size) { _ in unsafeImage }
        #endif
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipForward)]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: Self.skipForward) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipBackward)]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: -Self.skipBackward) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }
}
