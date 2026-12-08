import AVFoundation
import AudioStreaming

struct BMusicStreamNeedsCompleteFile: LocalizedError {
    let errorDescription: String? = "该音频格式需要完整缓存后播放。"
}

@MainActor
final class BMusicStreamPlayer: NSObject, AudioPlayerDelegate {
    private var player: AudioPlayer?
    private var equalizer: AVAudioUnitEQ?
    private let url: URL
    let duration: Double
    private var savedPosition: Double
    private var initialSeek: Double
    private var hasEntry = false
    private var gains: [Float] = Array(repeating: 0, count: 10)
    private var volume: Float
    private var wantsPlayback = false
    private var finished = false
    private var equalizerTask: Task<Void, Never>?
    var onEnded: (() -> Void)?
    var onFailure: ((Error) -> Void)?
    var onBufferingChanged: ((Bool) -> Void)?

    init(url: URL, duration: Double, volume: Float, startPosition: Double) {
        self.url = url
        self.duration = duration
        self.volume = volume
        savedPosition = max(0, min(duration, startPosition))
        initialSeek = savedPosition
    }

    var isPlaying: Bool { wantsPlayback && player?.state == .playing }
    var diagnostics: String {
        "stream state=\(String(describing: player?.state)) engine=\(player?.isEngineRunning ?? false) position=\(position)"
    }
    var position: Double {
        guard let player, !finished else { return savedPosition }
        return initialSeek > 0 ? initialSeek : min(duration, max(0, player.progress))
    }

    func play() {
        wantsPlayback = true
        if finished {
            stop()
            wantsPlayback = true
            savedPosition = 0
            initialSeek = 0
            finished = false
        }
        if player == nil { createPlayer() }
        else { player?.resume() }
    }

    func pause() {
        savedPosition = position
        wantsPlayback = false
        player?.pause()
    }

    func stop() {
        equalizerTask?.cancel()
        wantsPlayback = false
        player?.delegate = nil
        player?.stop()
        player = nil
        hasEntry = false
        equalizer = nil
    }

    func seek(to seconds: Double) {
        savedPosition = seconds.isFinite ? min(duration, max(0, seconds)) : 0
        initialSeek = savedPosition
        finished = false
        if let player, hasEntry {
            player.seek(to: savedPosition)
            initialSeek = 0
        }
    }

    func rebuild(resume: Bool) {
        savedPosition = position
        stop()
        initialSeek = savedPosition
        if resume { play() }
    }

    func ownsEngine(_ engine: AVAudioEngine?) -> Bool {
        guard let engine else { return false }
        return player?.mainMixerNode.engine === engine
    }

    func setVolume(_ value: Float) {
        volume = value
        player?.volume = value
    }

    func setEqualizer(gains: [Float], animated: Bool = true) {
        self.gains = gains
        guard let equalizer else { return }
        equalizerTask?.cancel()
        let globalGain = -max(0, gains.max() ?? 0)
        let apply: ([Float], Float) -> Void = { values, global in
            for (band, gain) in zip(equalizer.bands, values) { band.gain = gain }
            equalizer.globalGain = global
            equalizer.bypass = global == 0 && values.allSatisfy { $0 == 0 }
        }
        guard animated, isPlaying else { apply(gains, globalGain); return }
        let initial = equalizer.bands.map(\.gain)
        let initialGlobal = equalizer.globalGain
        equalizerTask = Task {
            for step in 1...12 {
                guard !Task.isCancelled else { return }
                let fraction = Float(step) / 12
                apply(zip(initial, gains).map { $0 + ($1 - $0) * fraction },
                      initialGlobal + (globalGain - initialGlobal) * fraction)
                do { try await Task.sleep(nanoseconds: 15_000_000) } catch { return }
            }
        }
    }

    private func createPlayer() {
        let configuration = AudioPlayerConfiguration(bufferSizeInSeconds: 40,
            secondsRequiredToStartPlaying: BMusicPlaybackDownloadPolicy.initialBufferDuration,
            gracePeriodAfterSeekInSeconds: 1, secondsRequiredToStartPlayingAfterBufferUnderrun: 5,
            enableLogs: ProcessInfo.processInfo.environment["BMUSIC_STREAM_DEBUG"] == "1")
        let player = AudioPlayer(configuration: configuration,
                                 networkConfiguration: BMusicStreamURLProtocol.sessionConfiguration(),
                                 automaticallyRetriesNetworkFailures: false,
                                 streamBytesConsumed: { url, count in
                                     BMusicStreamURLProtocol.bytesConsumed(url: url, count: count)
                                 })
        let equalizer = AVAudioUnitEQ(numberOfBands: 10)
        let frequencies: [Float] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
        for (band, frequency) in zip(equalizer.bands, frequencies) {
            band.filterType = .parametric
            band.frequency = frequency
            band.bandwidth = 0.5
            band.bypass = false
        }
        self.player = player
        self.equalizer = equalizer
        player.attach(node: equalizer)
        setEqualizer(gains: gains)
        player.volume = volume
        player.delegate = self
        onBufferingChanged?(true)
        player.play(url: url, headers: ["X-BMusic-Stream-Body": "1"])
    }

    nonisolated func audioPlayerDidStartPlaying(player: AudioPlayer, with entryId: AudioEntryId) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            self.hasEntry = true
            if self.initialSeek > 0 {
                player.seek(to: self.initialSeek)
                self.initialSeek = 0
            }
            if !self.wantsPlayback { player.pause() }
        }
    }

    nonisolated func audioPlayerStateChanged(player: AudioPlayer, with newState: AudioPlayerState, previous: AudioPlayerState) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            if !self.wantsPlayback && newState == .playing { player.pause(); return }
            if newState == .bufferring { self.onBufferingChanged?(true) }
            else if newState == .playing { self.onBufferingChanged?(false) }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(player: AudioPlayer, entryId: AudioEntryId,
                                                 stopReason: AudioPlayerStopReason, progress: Double, duration: Double) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player, stopReason == .eof else { return }
            self.savedPosition = self.duration
            self.finished = true
            self.wantsPlayback = false
            self.onEnded?()
        }
    }

    nonisolated func audioPlayerUnexpectedError(player: AudioPlayer, error: AudioPlayerError) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            let position = self.position
            self.stop()
            self.savedPosition = position
            self.initialSeek = position
            switch error {
            case .codecError, .streamParseBytesFailure, .audioSystemError(.fileStreamError):
                self.onFailure?(BMusicStreamNeedsCompleteFile())
            default:
                self.onFailure?(error)
            }
        }
    }

    nonisolated func audioPlayerDidFinishBuffering(player: AudioPlayer, with entryId: AudioEntryId) {}
    nonisolated func audioPlayerDidCancel(player: AudioPlayer, queuedItems: [AudioEntryId]) {}
    nonisolated func audioPlayerDidReadMetadata(player: AudioPlayer, metadata: [String: String]) {}
}
