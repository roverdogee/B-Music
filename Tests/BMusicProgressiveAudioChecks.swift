import AVFoundation
import Foundation

@main struct BMusicProgressiveAudioChecks {
    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        let base = URL(string: CommandLine.arguments[1])!
        let fixture = URL(fileURLWithPath: CommandLine.arguments[2])
        precondition(!BMusicPlaybackDownloadPolicy.shouldStream(duration: 360))
        precondition(BMusicPlaybackDownloadPolicy.shouldStream(duration: 361))
        precondition(!BMusicPlaybackDownloadPolicy.shouldStream(duration: .nan))
        precondition(BMusicPlaybackDownloadPolicy.seconds(from: "06:00") == 360)
        precondition(BMusicPlaybackDownloadPolicy.seconds(from: "1:02:03") == 3723)
        precondition(BMusicPlaybackDownloadPolicy.seconds(from: "未知") == 0)
        let boundedRange = try BMusicStreamURLProtocol.requestedRange("bytes=2-5", total: 20)
        let openRange = try BMusicStreamURLProtocol.requestedRange("bytes=7-", total: 20)
        precondition(boundedRange == 2..<6 && openRange == 7..<20)

        let resource = try BMusicProgressiveResource(url: base.appendingPathComponent("dedup.m4a"), headers: [:])
        async let first = resource.block(0)
        async let same = resource.block(0)
        let pair = try await (first, same)
        precondition(pair.0 == pair.1 && !pair.0.isEmpty)
        _ = try await resource.block(3)
        _ = try await resource.block(0)
        let file = try await resource.completeFile()
        let savedData = try Data(contentsOf: file)
        let originalData = try Data(contentsOf: fixture.appendingPathComponent("audio.m4a"))
        precondition(savedData == originalData)
        let (statsData, _) = try await URLSession.shared.data(from: base.appendingPathComponent("stats"))
        let stats = try JSONDecoder().decode([String: Int].self, from: statsData)
        precondition(stats.filter { $0.key.hasPrefix("/dedup.m4a:") }.values.allSatisfy { $0 == 1 })
        let offline = try BMusicProgressiveResource(url: base.appendingPathComponent("no-range.m4a"), headers: [:])
        let complete = try await offline.completeFile()
        let fallbackData = try Data(contentsOf: complete)
        precondition(fallbackData == savedData)
        let flaky = try BMusicProgressiveResource(url: base.appendingPathComponent("flaky.m4a"), headers: [:])
        let retained = try await flaky.block(0)
        var failed = false
        do { _ = try await flaky.block(1) } catch { failed = true }
        precondition(failed)
        let reused = try await flaky.block(0)
        precondition(reused == retained)
        _ = try await flaky.block(1)
        let (retryData, _) = try await URLSession.shared.data(from: base.appendingPathComponent("stats"))
        let retryStats = try JSONDecoder().decode([String: Int].self, from: retryData)
        precondition(retryStats["/flaky.m4a:0"] == 1 && retryStats["/flaky.m4a:262144"] == 2)
        print("PASS: 6-minute policy, duration parsing, shared blocks, random access, no-Range fallback and retry retaining downloaded data")

        for (path, initialSeek) in [("audio.m4a", 0.0), ("tail.m4a", 0.0), ("audio.m4a", 120.0)] {
            let source = try BMusicProgressiveResource(url: base.appendingPathComponent(path), headers: [:])
            let url = BMusicStreamURLProtocol.register(source)
            var probe = URLRequest(url: url)
            probe.setValue("bytes=0-1", forHTTPHeaderField: "Range")
            let configuration = BMusicStreamURLProtocol.sessionConfiguration()
            let session = URLSession(configuration: configuration)
            let (sessionData, sessionResponse) = try await session.data(for: probe)
            session.invalidateAndCancel()
            precondition(sessionData.count == 2 && sessionResponse is HTTPURLResponse)
            print("Transport ready: \(path)")
            let engine = BMusicAudioEngine()
            var error: Error?
            engine.onFailure = { error = $0 }
            engine.loadStream(url: url, duration: 400)
            engine.setVolume(0)
            let deadline = Date().addingTimeInterval(25)
            try engine.play()
            if initialSeek > 0 { try engine.seek(to: initialSeek) }
            while (!engine.isPlaying || engine.position < initialSeek + 0.1) && error == nil && Date() < deadline {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            if let error { throw error }
            if !engine.isPlaying { print(engine.outputDiagnostics) }
            precondition(engine.isPlaying, "stream never started: \(path)")
            precondition(engine.position >= initialSeek + 0.1, "initial buffering lost a seek")
            let fullyDownloaded = await source.isComplete
            precondition(!fullyDownloaded, "must start before the full audio is downloaded")
            try await Task.sleep(nanoseconds: 200_000_000)
            precondition(engine.position > 0)
            engine.setEqualizer(gains: [0, 1, 2, 0, 0, 0, 0, 0, -1, 0])
            engine.pause()
            let paused = engine.position
            try await Task.sleep(nanoseconds: 150_000_000)
            precondition(abs(engine.position - paused) < 0.1)
            try engine.seek(to: 250)
            try engine.play()
            let seekDeadline = Date().addingTimeInterval(15)
            while (engine.position < 250.1 || !engine.isPlaying) && error == nil && Date() < seekDeadline {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            if let error { throw error }
            precondition(engine.position >= 250.1 && engine.isPlaying, "seek failed: \(path)")
            try engine.rebuild(recreateEngine: true, resume: true)
            engine.stop()
            precondition(!engine.hasAudio && !engine.isPlaying)
            BMusicStreamURLProtocol.unregister(url)
            await source.cancel()
            print("PASS: \(path), early playback, live EQ, pause, remote seek, rebuild and stop")
        }
    }
}
