import CarPlay
import Foundation

@main struct BMusicCarPlayChecks {
    @MainActor static func main() async throws {
        let first = BMusicCarPlayPage(items: Array(0..<125), offset: 0, pageSize: 60)
        precondition(first.items == Array(0..<60) && first.previousOffset == nil && first.nextOffset == 60)
        let middle = BMusicCarPlayPage(items: Array(0..<125), offset: 60, pageSize: 60)
        precondition(middle.items == Array(60..<120) && middle.previousOffset == 0 && middle.nextOffset == 120)
        let last = BMusicCarPlayPage(items: Array(0..<125), offset: 120, pageSize: 60)
        precondition(last.items == Array(120..<125) && last.previousOffset == 60 && last.nextOffset == nil)
        let empty = BMusicCarPlayPage<Int>(items: [], offset: 120, pageSize: 60)
        precondition(empty.items.isEmpty && empty.previousOffset == nil && empty.nextOffset == nil)
        let shrunk = BMusicCarPlayPage(items: Array(0..<5), offset: 120, pageSize: 60)
        precondition(shrunk.items == Array(0..<5))
        let badSize = BMusicCarPlayPage(items: [1, 2], offset: -1, pageSize: 0)
        precondition(badSize.items == [1] && badSize.nextOffset == 1)

        let suite = "bmusic-carplay-check-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = BMusicLibraryStore(defaults: defaults)
        let tracks = (0..<5).map { index -> BMusicVideo in
            var item = BMusicVideo.placeholder(bvid: "carplay-check-\(index)")
            item.title = "Track \(index)"
            return item
        }
        let playlist = BMusicPlaylist(name: "Test", items: tracks)
        store.save(BMusicLibrarySnapshot(queue: tracks, favorites: tracks, recentlyPlayed: [tracks[2]], playlists: [playlist]))
        let model = BMusicViewModel(libraryStore: store)
        let car = BMusicCarPlayController(model: model)
        let browser = car.makeBrowserTemplate()
        precondition(browser.templates.compactMap(\.tabTitle) == ["歌单", "队列", "最近"])
        precondition((browser.templates.first as? CPListTemplate)?.title == "歌单")
        let idleQueue = model.queue.map(\.id)
        car.showDefaultScreen()
        precondition(!model.isPlaying && model.queue.map(\.id) == idleQueue)
        await Task.yield()
        model.currentItem = tracks[2]
        precondition(car.items(for: .favorites).map(\.id) == tracks.map(\.id))
        let menu = car.makePlaylistSections()[0]
        precondition((menu.items[0] as? CPListItem)?.text == "我的收藏")
        precondition((menu.items[0] as? CPListItem)?.detailText == "5 首")
        precondition((menu.items[1] as? CPListItem)?.text == "Test")
        precondition((menu.items.last as? CPListItem)?.text == "已缓存音乐")
        precondition(car.items(for: .playlist(playlist.id)).map(\.id) == tracks.map(\.id))
        precondition(car.items(for: .playlist(UUID())).isEmpty)
        precondition(car.items(for: .queue).map(\.id) == [tracks[2], tracks[3], tracks[4], tracks[0], tracks[1]].map(\.id))
        car.toggleCurrentFavorite()
        precondition(!model.isFavorite(tracks[2]))
        precondition(!store.load().favorites.contains { $0.id == tracks[2].id })
        car.toggleCurrentFavorite()
        precondition(model.isFavorite(tracks[2]))
        precondition(!CPNowPlayingTemplate.shared.isUpNextButtonEnabled)
        precondition(CPNowPlayingTemplate.shared.nowPlayingButtons.count == 2)
        precondition(CPNowPlayingTemplate.shared.nowPlayingButtons.allSatisfy { !$0.isSelected })
        precondition(store.load().favorites.filter { $0.id == tracks[2].id }.count == 1)
        // The same button action must follow the new current track, not capture an old song.
        model.currentItem = tracks[3]
        car.toggleCurrentFavorite()
        precondition(model.isFavorite(tracks[2]) && !model.isFavorite(tracks[3]))
        model.cyclePlaybackMode()
        precondition(model.playbackMode == .repeatOne)
        car.toggleCurrentFavorite()
        precondition(CPNowPlayingTemplate.shared.nowPlayingButtons.allSatisfy { !$0.isSelected })
        model.cyclePlaybackMode()
        precondition(model.playbackMode == .shuffle)
        precondition(Set(car.items(for: .queue).map(\.id)) == Set(tracks.map(\.id)))
        precondition(car.items(for: .queue).first?.id == tracks[3].id)
        model.cyclePlaybackMode()
        precondition(model.playbackMode == .listLoop)
        model.isPlaying = true
        let queueIDs = model.queue.map(\.id)
        car.disconnect()
        precondition(model.isPlaying && model.currentItem?.id == tracks[3].id && model.queue.map(\.id) == queueIDs)
        print("PASS: CarPlay three-tab browser, idle entry, pagination, library sources, queue order, current-track favorite persistence, modes, and disconnect state")
    }
}
