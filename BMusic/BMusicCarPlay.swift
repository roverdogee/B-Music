import CarPlay
import Combine
import UIKit
import os

struct BMusicCarPlayPage<Item> {
    let items: [Item]
    let previousOffset: Int?
    let nextOffset: Int?

    init(items: [Item], offset: Int, pageSize: Int) {
        let size = max(1, pageSize)
        let start = min(max(0, offset), max(0, items.count - 1)) / size * size
        let end = min(items.count, start + size)
        self.items = Array(items[start..<end])
        previousOffset = start > 0 ? max(0, start - size) : nil
        nextOffset = end < items.count ? end : nil
    }
}

@MainActor
final class BMusicCarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var controller: BMusicCarPlayController?

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                 didConnect interfaceController: CPInterfaceController) {
        controller?.disconnect()
        controller = BMusicCarPlayController(interfaceController: interfaceController, model: .shared)
        controller?.connect()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                 didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        controller?.disconnect()
        controller = nil
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        controller?.showDefaultScreen()
    }
}

@MainActor
final class BMusicCarPlayController: NSObject {
    enum Source: Equatable {
        case favorites, recent, queue, cached, playlist(UUID)
    }

    private struct ListBinding {
        weak var template: CPListTemplate?
        let source: Source
        var offset: Int
    }

    private weak var interfaceController: CPInterfaceController?
    private let model: BMusicViewModel
    private let logger = Logger(subsystem: "com.bmusic.ios", category: "CarPlay")
    private let nowPlaying = CPNowPlayingTemplate.shared
    private let playlists = CPListTemplate(title: "歌单", sections: [])
    private let recent = CPListTemplate(title: "最近播放", sections: [])
    private let queue = CPListTemplate(title: "播放队列", sections: [])
    private var root: CPTabBarTemplate?
    private var lists: [ListBinding] = []
    private var changes: AnyCancellable?
    private var refreshTask: Task<Void, Never>?
    private var cachedIDs: Set<String> = []
    private var playlistOffset = 0
    private var connected = false
    private var rootReady = false
    private var presentingNowPlaying = false
    private var displayedCurrentID: String?

    init(interfaceController: CPInterfaceController? = nil, model: BMusicViewModel) {
        self.interfaceController = interfaceController
        self.model = model
    }

    func connect() {
        guard interfaceController != nil else { return }
        connected = true
        rootReady = false
        let root = makeBrowserTemplate()
        self.root = root
        nowPlaying.isUpNextButtonEnabled = false
        nowPlaying.isAlbumArtistButtonEnabled = false
        render()
        interfaceController?.setRootTemplate(root, animated: false) { [weak self] success, error in
            guard let self, self.connected else { return }
            guard success else {
                self.logPresentationError(error)
                return
            }
            self.rootReady = true
            self.showDefaultScreen()
        }
        changes = model.objectWillChange.sink { [weak self] _ in
            self?.scheduleRefresh()
        }
        scheduleRefresh()
        Task { [weak self] in await self?.model.refreshUser() }
    }

    func makeBrowserTemplate() -> CPTabBarTemplate {
        for (template, title, symbol) in [(playlists, "歌单", "music.note.list"),
                                          (queue, "队列", "list.bullet"), (recent, "最近", "clock")] {
            template.tabTitle = title
            template.tabImage = UIImage(systemName: symbol)
            template.emptyViewTitleVariants = ["暂无内容"]
            template.emptyViewSubtitleVariants = ["请先在 iPhone 上添加音乐。"]
        }
        lists = [ListBinding(template: queue, source: .queue, offset: 0),
                 ListBinding(template: recent, source: .recent, offset: 0)]
        let tabs = Array([playlists, queue, recent].prefix(CPTabBarTemplate.maximumTabCount))
        return CPTabBarTemplate(templates: tabs)
    }

    func showDefaultScreen() {
        guard connected, rootReady, model.currentItem != nil else { return }
        showNowPlaying(animated: false)
    }

    func disconnect() {
        connected = false
        rootReady = false
        presentingNowPlaying = false
        changes?.cancel()
        changes = nil
        refreshTask?.cancel()
        refreshTask = nil
        lists = []
        root = nil
        interfaceController = nil
        // Audio/session ownership belongs to the shared player, not the car scene.
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            let ids = await BMusicAudioCache.shared.availableCacheIDs()
            guard !Task.isCancelled, let self, self.connected else { return }
            self.cachedIDs = ids
            self.render()
        }
    }

    private func render() {
        lists.removeAll { $0.template == nil }
        if displayedCurrentID != model.currentItem?.id {
            for index in lists.indices where lists[index].source == .queue { lists[index].offset = 0 }
            displayedCurrentID = model.currentItem?.id
        }
        for binding in lists {
            if let template = binding.template { renderList(template, source: binding.source, offset: binding.offset) }
        }
        renderPlaylists()
        updateNowPlaying()
    }

    func items(for source: Source) -> [BMusicVideo] {
        switch source {
        case .favorites: return model.favorites
        case .recent: return model.recentlyPlayed
        case .queue: return model.playbackQueueDisplayItems
        case .playlist(let id): return model.playlist(id: id)?.items ?? []
        case .cached:
            var seen: Set<String> = []
            return (model.favorites + model.playlists.flatMap(\.items) + model.recentlyPlayed + model.queue)
                .filter { isCached($0) && seen.insert($0.id).inserted }
        }
    }

    private func isCached(_ item: BMusicVideo) -> Bool {
        cachedIDs.contains(item.id) || (item.partNumber == 1 && cachedIDs.contains(item.bvid))
    }

    private func renderPlaylists() {
        playlists.updateSections(makePlaylistSections())
    }

    func makePlaylistSections() -> [CPListSection] {
        let favorite = CPListItem(text: "我的收藏", detailText: "\(items(for: .favorites).count) 首",
                                  image: UIImage(systemName: "heart.fill"))
        favorite.accessoryType = .disclosureIndicator
        favorite.handler = { [weak self] _, completion in
            completion()
            self?.openList(title: "我的收藏", source: .favorites)
        }
        let offline = CPListItem(text: "已缓存音乐", detailText: "\(items(for: .cached).count) 首",
                                 image: UIImage(systemName: "arrow.down.circle"))
        offline.accessoryType = .disclosureIndicator
        offline.handler = { [weak self] _, completion in
            completion()
            self?.openList(title: "已缓存音乐", source: .cached)
        }
        let page = BMusicCarPlayPage(items: model.playlists, offset: playlistOffset,
                                    pageSize: min(60, max(1, Int(CPListTemplate.maximumItemCount) - 4)))
        var rows = [favorite]
        rows += page.items.map { playlist in
            let row = CPListItem(text: playlist.name, detailText: "\(playlist.items.count) 首",
                                 image: UIImage(systemName: "music.note.list"))
            row.accessoryType = .disclosureIndicator
            row.handler = { [weak self] _, completion in
                completion()
                self?.openList(title: playlist.name, source: .playlist(playlist.id))
            }
            return row
        }
        for (title, offset) in [("上一页", page.previousOffset), ("下一页", page.nextOffset)] {
            guard let offset else { continue }
            let row = CPListItem(text: title, detailText: nil)
            row.handler = { [weak self] _, completion in
                completion()
                self?.playlistOffset = offset
                self?.renderPlaylists()
            }
            rows.append(row)
        }
        rows.append(offline)
        return [CPListSection(items: rows)]
    }

    private func renderList(_ template: CPListTemplate, source: Source, offset: Int) {
        let page = BMusicCarPlayPage(items: items(for: source), offset: offset,
                                    pageSize: min(60, max(1, Int(CPListTemplate.maximumItemCount) - 2)))
        var rows = page.items.map { item in
            let status = model.currentItem?.id == item.id && model.isResolvingPlayback ? "加载中" : (isCached(item) ? "已缓存" : "")
            let detail = [item.author, status].filter { !$0.isEmpty }.joined(separator: " · ")
            let artwork = item.coverURL.flatMap { BMusicImageMemoryCache.shared.image(for: $0) }
            let row = CPListItem(text: item.title, detailText: detail,
                                 image: artwork ?? UIImage(systemName: "music.note"))
            row.isPlaying = model.currentItem?.id == item.id
            row.playingIndicatorLocation = .trailing
            row.handler = { [weak self] _, completion in
                completion()
                self?.play(itemID: item.id, source: source)
            }
            return row
        }
        for (title, offset) in [("上一页", page.previousOffset), ("下一页", page.nextOffset)] {
            guard let offset else { continue }
            let row = CPListItem(text: title, detailText: nil)
            row.handler = { [weak self, weak template] _, completion in
                completion()
                guard let self, let template else { return }
                if let index = self.lists.firstIndex(where: { $0.template === template }) { self.lists[index].offset = offset }
                self.renderList(template, source: source, offset: offset)
            }
            rows.append(row)
        }
        template.emptyViewTitleVariants = [source == .cached ? "还没有缓存音乐" : "暂无音乐"]
        template.emptyViewSubtitleVariants = ["请先在 iPhone 上添加音乐。"]
        template.updateSections(rows.isEmpty ? [] : [CPListSection(items: rows)])
    }

    private func openList(title: String, source: Source) {
        let list = CPListTemplate(title: title, sections: [])
        lists.append(ListBinding(template: list, source: source, offset: 0))
        renderList(list, source: source, offset: 0)
        push(list)
    }

    private func play(itemID: String, source: Source) {
        let context = items(for: source)
        guard let item = context.first(where: { $0.id == itemID }) else { return }
        Task { [weak self, model] in
            if source == .queue { await model.play(item) }
            else { await model.play(item, in: context) }
            guard let self, self.connected, model.currentItem?.id == item.id, !model.errorMessage.isEmpty else { return }
            self.showError(model.errorMessage)
        }
        showNowPlaying()
    }

    private func updateNowPlaying() {
        let item = model.currentItem
        let isFavorite = item.map { model.isFavorite($0) } ?? false
        let heart = UIImage(systemName: isFavorite ? "heart.fill" : "heart")!
        let favorite = CPNowPlayingImageButton(image: heart) { [weak self] _ in
            self?.toggleCurrentFavorite()
        }
        favorite.isEnabled = item != nil
        let mode = CPNowPlayingImageButton(image: UIImage(systemName: model.playbackMode.systemImage)!) { [weak self] _ in
            self?.model.cyclePlaybackMode()
            self?.updateNowPlaying()
        }
        mode.isEnabled = !model.queue.isEmpty
        nowPlaying.isUpNextButtonEnabled = false
        nowPlaying.updateNowPlayingButtons([favorite, mode])
    }

    func toggleCurrentFavorite() {
        guard let current = model.currentItem else { return }
        model.toggleFavorite(current)
        updateNowPlaying()
    }

    private func showNowPlaying(animated: Bool = true) {
        guard let interfaceController, !presentingNowPlaying,
              interfaceController.topTemplate !== nowPlaying else { return }
        presentingNowPlaying = true
        if interfaceController.templates.contains(where: { $0 === nowPlaying }) {
            interfaceController.pop(to: nowPlaying, animated: animated) { [weak self] success, error in
                self?.presentingNowPlaying = false
                if !success { self?.logPresentationError(error) }
            }
        } else if interfaceController.topTemplate === root {
            pushNowPlaying(animated: animated)
        } else {
            // Keep Now Playing directly above the browser, never above a song list.
            interfaceController.popToRootTemplate(animated: false) { [weak self] success, error in
                guard let self, self.connected else { return }
                guard success else {
                    self.presentingNowPlaying = false
                    self.logPresentationError(error)
                    return
                }
                self.pushNowPlaying(animated: animated)
            }
        }
    }

    private func pushNowPlaying(animated: Bool) {
        interfaceController?.pushTemplate(nowPlaying, animated: animated) { [weak self] success, error in
            self?.presentingNowPlaying = false
            if !success { self?.logPresentationError(error) }
        }
    }

    private func push(_ template: CPTemplate, animated: Bool = true) {
        interfaceController?.pushTemplate(template, animated: animated) { [weak self] success, error in
            if !success { self?.logPresentationError(error) }
        }
    }

    private func showError(_ message: String) {
        guard interfaceController?.presentedTemplate == nil else { return }
        let dismiss = CPAlertAction(title: "好", style: .cancel) { [weak self] _ in
            self?.interfaceController?.dismissTemplate(animated: true, completion: { _, _ in })
        }
        let alert = CPAlertTemplate(titleVariants: [message], actions: [dismiss])
        interfaceController?.presentTemplate(alert, animated: true) { [weak self] success, error in
            if !success { self?.logPresentationError(error) }
        }
    }

    private func logPresentationError(_ error: Error?) {
        logger.error("CarPlay template operation failed: code=\((error as NSError?)?.code ?? 0, privacy: .public)")
    }
}
