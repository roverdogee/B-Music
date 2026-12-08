import Foundation
import UIKit

@main struct BMusicStabilityChecks {
    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        var scrub = BMusicScrubbingState()
        scrub.begin(position: 5, itemID: "first")
        scrub.update(80)
        for _ in 0..<10 { precondition(scrub.position == 80 && scrub.isEditing) }
        precondition(scrub.finish(itemID: "first") == 80)
        scrub.begin(position: 5, itemID: "first")
        scrub.update(80)
        scrub.cancel()
        scrub.update(120)
        precondition(scrub.finish(itemID: "second") == nil)
        scrub.begin(position: 2, itemID: "second")
        scrub.update(12)
        precondition(scrub.finish(itemID: "second") == 12)

        var budget = BMusicPlaybackRecoveryBudget()
        for delay: Double in [10, 20, 40] {
            precondition(budget.delay(limit: 3) == delay)
            budget.consumeAttempt()
        }
        precondition(budget.delay(limit: 3) == nil)
        budget.recordProgress(position: 1, time: 100)
        budget.recordProgress(position: 300, time: 101)
        precondition(budget.attempts == 3, "a seek must not reset the retry budget")
        budget.recordProgress(position: 315, time: 116)
        precondition(budget.attempts == 0)
        budget.consumeAttempt()
        precondition(budget.delay(limit: 1) == nil && budget.delay(limit: 0) == nil)
        precondition(BMusicViewModel.playbackRetryLimit(for: BiliApiError.requestBlocked) == 0)
        precondition(BMusicViewModel.playbackRetryLimit(for: BiliApiError.httpStatus(403)) == 0)
        precondition(BMusicViewModel.playbackRetryLimit(for: BiliApiError.httpStatus(503)) == 3)
        precondition(BMusicViewModel.playbackRetryLimit(for: BMusicHTTPPlaybackError(status: 403)) == 1)
        precondition(BMusicViewModel.playbackRetryLimit(for: BMusicHTTPPlaybackError(status: 412)) == 0)
        precondition(BMusicViewModel.playbackRetryLimit(for: URLError(.timedOut)) == 3)
        precondition(BMusicViewModel.playbackRetryLimit(for: URLError(.cancelled)) == 0)

        let suite = "bmusic-stability-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = BMusicLibraryStore(defaults: defaults)
        let model = BMusicViewModel(libraryStore: store, monitorNetwork: false)
        let tracks = (0..<7).map { BMusicVideo.placeholder(bvid: "stability-\($0)") }
        model.currentItem = tracks[1]
        model.searchText = "test"
        model.results = Array(tracks.prefix(4))
        model.playbackMode = .shuffle
        model.prepareSearchQueue(startingAt: tracks[1])
        let originalOrder = model.queue.map(\.id)
        model.results = tracks
        model.appendLoadedSearchResultsToActiveQueue([tracks[4], tracks[5], tracks[4], tracks[6]])
        precondition(Array(model.queue.prefix(4)).map(\.id) == originalOrder)
        precondition(Set(model.queue.suffix(3).map(\.id)) == Set(tracks.suffix(3).map(\.id)))
        precondition(store.load().queueBaseline.map(\.id) == tracks.map(\.id))
        model.appendLoadedSearchResultsToActiveQueue([tracks[4], tracks[6]])
        precondition(model.queue.count == 7)
        model.createPlaylist(named: "Before")
        let list = model.playlists[0]
        model.renamePlaylist(list.id, to: "After")
        precondition(store.load().playlists[0].name == "After")

        model.handleAudioEvent("native-audio-state", payload: ["state": "failed", "message": "Blocked", "retryLimit": 0])
        precondition(model.playbackDetail.contains("自动重试已停止"))
        model.setPlaybackNetworkAvailable(false)
        model.handleAudioEvent("native-audio-state", payload: ["state": "failed", "message": "Offline", "retryLimit": 3])
        precondition(model.playbackDetail.contains("等待网络恢复"))
        model.setPlaybackNetworkAvailable(true)
        precondition(model.playbackDetail.contains("10 秒后"))
        model.handleAudioEvent("native-audio-state", payload: ["state": "paused"])
        model.setPlaybackNetworkAvailable(false)
        model.setPlaybackNetworkAvailable(true)
        precondition(model.playbackDetail == "已暂停", "network restoration must not override a user pause")
        print("PASS: scrubbing, track changes, bounded retry, offline/pause handling, stable shuffle pagination and rename persistence")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stability-backups-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let names = ["Same", "Same", "a/b", "a\\b", String(repeating: "家庭👨‍👩‍👧‍👦", count: 100)]
        let backups = names.enumerated().map { index, name in
            BMusicListBackup(kind: .playlist, name: name, playlistID: UUID(), items: [tracks[index]])
        }
        let urls = try BMusicListBackupFiles.write(backups, baseDirectory: directory)
        precondition(urls.count == 5 && Set(urls).count == 5)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for (index, url) in urls.enumerated() {
            let backup = try decoder.decode(BMusicListBackup.self, from: Data(contentsOf: url))
            precondition(backup.name == names[index] && backup.items[0].id == tracks[index].id)
        }
        BMusicListBackupFiles.removeExpired(baseDirectory: directory)
        precondition(FileManager.default.fileExists(atPath: urls[0].path))
        let parent = urls[0].deletingLastPathComponent()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90000)], ofItemAtPath: parent.path)
        BMusicListBackupFiles.removeExpired(baseDirectory: directory)
        precondition(!FileManager.default.fileExists(atPath: parent.path))
        let fresh = try BMusicListBackupFiles.write(backups, baseDirectory: directory)
        BMusicListBackupFiles.remove(fresh, baseDirectory: directory)
        precondition(!FileManager.default.fileExists(atPath: fresh[0].path))
        precondition("<em>歌</em>&lt;&gt;&nbsp;&apos;&#39;&#x1F3B5;".cleanedHTML() == "歌<> ''🎵")
        precondition("&amp;lt;".cleanedHTML() == "&lt;")
        print("PASS: collision-free Unicode backup files, lossless contents, expiry/share cleanup and HTML entities")

        let navigation = UINavigationController(rootViewController: UIViewController())
        navigation.loadViewIfNeeded()
        navigation.pushViewController(UIViewController(), animated: false)
        let gesture = navigation.interactivePopGestureRecognizer!
        let systemDelegate = gesture.delegate
        var begins = 0
        var parentCoordinator: InteractivePopGestureEnabler.Coordinator? = .init(onBegin: { begins += 1 })
        weak var weakParent: InteractivePopGestureEnabler.Coordinator?
        weakParent = parentCoordinator
        parentCoordinator!.attach(to: navigation)
        precondition(gesture.delegate === parentCoordinator)
        let child = InteractivePopGestureEnabler.Coordinator(onBegin: {})
        child.attach(to: navigation)
        parentCoordinator!.deactivate()
        parentCoordinator = nil
        child.deactivate()
        precondition(gesture.delegate === systemDelegate)
        precondition(weakParent == nil, "nested gesture coordinators must not leak")
        child.attach(to: navigation)
        precondition(gesture.delegate === systemDelegate, "a late attachment must not reactivate a dismissed page")
        let rootCoordinator = InteractivePopGestureEnabler.Coordinator(onBegin: { begins += 1 })
        rootCoordinator.attach(to: navigation)
        _ = navigation.popToRootViewController(animated: false)
        precondition(!rootCoordinator.gestureRecognizerShouldBegin(gesture) && begins == 0)
        rootCoordinator.deactivate()
        precondition(gesture.delegate === systemDelegate)
        print("PASS: native navigation delegate restoration, nested dismissal, late callbacks and root swipe protection")
    }
}
