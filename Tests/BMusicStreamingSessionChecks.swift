import AVFoundation
import Foundation

@main struct BMusicStreamingSessionChecks {
    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        let base = URL(string: CommandLine.arguments[1])!
        let id = "stream-session-check-\(UUID().uuidString)"
        let originalIDs = await BMusicAudioCache.shared.cachedIDs()
        var states: [String] = []
        var position: Double = 0
        var nativePlaying = false
        var retryLimit: Int?
        let native = NativeAudioPlayer { event, payload in
            if event == "native-audio-state", let state = payload["state"] as? String { states.append(state) }
            if event == "native-audio-state", payload["state"] as? String == "failed" { retryLimit = payload["retryLimit"] as? Int }
            if event == "native-audio-progress" {
                position = payload["position"] as? Double ?? 0
                nativePlaying = payload["isPlaying"] as? Bool ?? false
            }
        }
        native.setVolumeBalancingEnabled(false)
        do {
            let liveTemporary = try BMusicProgressiveResource(url: base.appendingPathComponent("native.m4a"), headers: [:])
            let orphan = FileManager.default.temporaryDirectory.appendingPathComponent("bmusic-stream-orphan-\(UUID().uuidString).m4a")
            FileManager.default.createFile(atPath: orphan.path, contents: Data([1, 2, 3]))
            _ = NativeAudioPlayer.removeStaleTemporaryAudio()
            precondition(FileManager.default.fileExists(atPath: liveTemporary.fileURL.path))
            precondition(!FileManager.default.fileExists(atPath: orphan.path))
            let result = try await native.play(url: base.appendingPathComponent("native.m4a").absoluteString,
                title: "Local stream check", artist: "Test", artworkURL: nil, cacheID: id, duration: 400) as? [String: Any]
            precondition(result?["streaming"] as? Bool == true)
            try await waitUntil { nativePlaying && position > 0.2 }
            precondition(!states.contains("failed"))
            _ = native.pause()
            let paused = position
            try await Task.sleep(nanoseconds: 200_000_000)
            precondition(abs(position - paused) < 0.1)
            native.setEqualizerPreset(.carClear)
            _ = native.seek(seconds: 180)
            _ = native.resume()
            try await waitUntil { nativePlaying && position > 180.1 }

            NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil,
                userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
            try await Task.sleep(nanoseconds: 200_000_000)
            precondition(states.last == "paused")
            _ = native.resume()
            try await waitUntil { nativePlaying && position > 180.3 }

            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
            try await Task.sleep(nanoseconds: 150_000_000)
            precondition(states.last == "paused")
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                           AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
            try await waitUntil { nativePlaying && position > 180.6 }
            let cacheDeadline = Date().addingTimeInterval(15)
            while await BMusicAudioCache.shared.cachedURL(for: id) == nil, Date() < cacheDeadline {
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            let cachedURL = await BMusicAudioCache.shared.cachedURL(for: id)
            precondition(cachedURL != nil, "stream did not become a full cache")
            _ = native.stop()
            let (beforeData, _) = try await URLSession.shared.data(from: base.appendingPathComponent("stats"))
            let before = try JSONDecoder().decode([String: Int].self, from: beforeData)
            let cached = try await native.playCached(cacheID: id, title: "Cached", artist: "Test", artworkURL: nil)
            precondition(cached)
            try await Task.sleep(nanoseconds: 350_000_000)
            let (afterData, _) = try await URLSession.shared.data(from: base.appendingPathComponent("stats"))
            let after = try JSONDecoder().decode([String: Int].self, from: afterData)
            precondition(before == after, "cached replay made another audio request")
            precondition(after.filter { $0.key.hasPrefix("/native.m4a:") }.values.allSatisfy { $0 == 1 })
            _ = native.stop()
            position = 0
            nativePlaying = false
            _ = try await native.play(url: base.appendingPathComponent("fragmented.m4a").absoluteString,
                title: "Fragmented check", artist: "Test", artworkURL: nil, cacheID: "\(id)-fragmented", duration: 400)
            try await waitUntil { nativePlaying && position > 0.2 }
            _ = native.stop()
            let superseded = Task { try await native.play(url: base.appendingPathComponent("superseded.m4a").absoluteString,
                title: "Old stream", artist: "Test", artworkURL: nil, cacheID: "\(id)-superseded", duration: 400) }
            await Task.yield()
            _ = try await native.playCached(cacheID: id, title: "Final cached track", artist: "Test", artworkURL: nil)
            _ = await superseded.result
            try await Task.sleep(nanoseconds: 400_000_000)
            precondition(states.last == "playing")
            _ = native.stop()
            for (status, expectedLimit) in [(403, 1), (412, 0), (503, 3)] {
                retryLimit = nil
                _ = try await native.play(url: base.appendingPathComponent("status-\(status).m4a").absoluteString,
                    title: "Failure check", artist: "Test", artworkURL: nil, cacheID: "\(id)-status-\(status)", duration: 400)
                try await waitUntil { retryLimit != nil }
                precondition(retryLimit == expectedLimit, "HTTP status lost across the streaming transport")
                let (first, _) = try await URLSession.shared.data(from: base.appendingPathComponent("stats"))
                try await Task.sleep(nanoseconds: 1_500_000_000)
                let (second, _) = try await URLSession.shared.data(from: base.appendingPathComponent("stats"))
                precondition(first == second, "library-level retry bypassed the app recovery policy")
                _ = native.stop()
            }
            await BMusicAudioCache.shared.clear(keeping: originalIDs)
            print("PASS: iOS streaming, progress after seeks, EQ, output recovery, interruptions, zero-download replay, fragmented MP4 and stale requests")
        } catch {
            _ = native.stop()
            await BMusicAudioCache.shared.clear(keeping: originalIDs)
            throw error
        }
    }

    @MainActor private static func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !condition(), Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        guard condition() else { throw NSError(domain: "BMusicStreamingCheck", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for actual streaming progress"] ) }
    }
}
