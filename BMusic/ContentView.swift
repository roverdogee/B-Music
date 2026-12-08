import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit
import Network

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @StateObject private var viewModel = BMusicViewModel.shared
    @State private var selectedTab: BMusicTab = .home

    var body: some View {
        GeometryReader { proxy in
            let showsPersistentPlayer = horizontalSizeClass == .regular
                && verticalSizeClass != .compact && proxy.size.width >= 700
            HStack(spacing: 0) {
                mainTabs(showsPersistentPlayer: showsPersistentPlayer)
                    .environment(\.horizontalSizeClass, showsPersistentPlayer ? .compact : horizontalSizeClass)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsPersistentPlayer {
                    Divider()
                    PlayerScreen(viewModel: viewModel, isEmbedded: true)
                        .frame(width: min(520, (proxy.size.width - 1) * 0.5))
                }
            }
            .sheet(isPresented: $viewModel.showLogin) {
                NavigationStack {
                    LoginScreen(viewModel: viewModel)
                        .navigationTitle("B 站登录")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") {
                                    viewModel.showLogin = false
                                }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $viewModel.showWebLogin) {
                NavigationStack {
                    WebLoginScreen(viewModel: viewModel)
                        .navigationTitle("网页登录")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("关闭") {
                                    viewModel.showWebLogin = false
                                }
                            }
                        }
                }
            }
            .sheet(isPresented: $viewModel.showPlaylistPicker) {
                NavigationStack {
                    PlaylistPickerScreen(viewModel: viewModel)
                        .navigationTitle("加入播放列表")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") {
                                    viewModel.showPlaylistPicker = false
                                }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
                .presentationBackground(Color.clear)
            }
            .sheet(isPresented: Binding(
                get: { viewModel.showPlayer && !showsPersistentPlayer },
                set: { viewModel.showPlayer = $0 }
            )) {
                PlayerScreen(viewModel: viewModel)
                    .presentationDetents([.large])
                    .sheet(isPresented: $viewModel.showVideoParts) {
                        VideoPartsScreen(viewModel: viewModel)
                    }
            }
            .sheet(isPresented: Binding(
                get: { viewModel.showVideoParts && (showsPersistentPlayer || !viewModel.showPlayer) },
                set: { viewModel.showVideoParts = $0 }
            )) {
                VideoPartsScreen(viewModel: viewModel)
            }
            .onChange(of: showsPersistentPlayer) { _, isWide in
                if isWide { viewModel.showPlayer = false }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let notice = viewModel.loginNotice {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark")
                    Text(notice)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("登录") { viewModel.startWebLogin() }
                        .font(.footnote.weight(.semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await viewModel.refreshUser()
                do { try await Task.sleep(nanoseconds: 120_000_000_000) }
                catch { return }
            }
        }
    }

    private func mainTabs(showsPersistentPlayer: Bool) -> some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                SearchScreen(viewModel: viewModel)
                    .navigationTitle("首页")
            }
            .miniPlayerInset(viewModel: viewModel, enabled: !showsPersistentPlayer)
            .tabItem {
                Label("首页", systemImage: "house.fill")
            }
            .tag(BMusicTab.home)

            NavigationStack {
                LibraryScreen(viewModel: viewModel, section: .playlists)
            }
            .miniPlayerInset(viewModel: viewModel, enabled: !showsPersistentPlayer)
            .tabItem {
                Label("歌单", systemImage: "music.note.list")
            }
            .tag(BMusicTab.playlists)

            NavigationStack {
                LibraryScreen(viewModel: viewModel, section: .following)
            }
            .miniPlayerInset(viewModel: viewModel, enabled: !showsPersistentPlayer)
            .tabItem {
                Label("UP 主", systemImage: "person.2.fill")
            }
            .tag(BMusicTab.following)

            NavigationStack {
                SettingsScreen(viewModel: viewModel)
                    .navigationTitle("设置")
            }
            .miniPlayerInset(viewModel: viewModel, enabled: !showsPersistentPlayer)
            .tabItem {
                Label("设置", systemImage: "gearshape")
            }
            .tag(BMusicTab.settings)

        }
    }
}

private enum BMusicTab: Hashable {
    case home
    case playlists
    case following
    case settings
}

enum BMusicResultSort: String, CaseIterable, Identifiable {
    case `default`
    case latest
    case mostPlayed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .default:
            return "综合"
        case .latest:
            return "最新"
        case .mostPlayed:
            return "播放最多"
        }
    }

    var biliSearchOrder: String {
        switch self {
        case .default:
            return "totalrank"
        case .latest:
            return "pubdate"
        case .mostPlayed:
            return "click"
        }
    }

    var biliSpaceOrder: String {
        switch self {
        case .default, .latest:
            return "pubdate"
        case .mostPlayed:
            return "click"
        }
    }
}



private extension View {
    func miniPlayerInset(viewModel: BMusicViewModel, enabled: Bool = true) -> some View {
        safeAreaInset(edge: .bottom, spacing: 8) {
            if enabled {
                MiniPlayer(viewModel: viewModel)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
    }
}

private struct SearchScreen: View {
    @ObservedObject var viewModel: BMusicViewModel

    var body: some View {
        List {
            if !viewModel.errorMessage.isEmpty {
                Section {
                    Label(viewModel.errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }

            Section {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索音乐，或粘贴 BV 号 / B 站链接", text: $viewModel.searchText)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await viewModel.search(reset: true) }
                        }
                    if !viewModel.searchText.isEmpty {
                        Button {
                            viewModel.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    Task { await viewModel.search(reset: true) }
                } label: {
                    if viewModel.isSearching {
                        ProgressView()
                    } else {
                        Label("搜索", systemImage: "arrow.right.circle.fill")
                    }
                }
                .disabled(viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSearching)
            }

            Section {
                if viewModel.results.isEmpty && !viewModel.hasSearchContext {
                    if viewModel.weeklyChartItems.isEmpty {
                        if viewModel.isLoadingWeeklyChart {
                            HStack {
                                Spacer()
                                ProgressView("正在加载音乐榜")
                                Spacer()
                            }
                        } else if !viewModel.weeklyChartError.isEmpty {
                            ContentUnavailableView(
                                "音乐榜加载失败",
                                systemImage: "exclamationmark.triangle",
                                description: Text(viewModel.weeklyChartError)
                            )
                            Button {
                                Task { await viewModel.refreshWeeklyChart(force: true) }
                            } label: {
                                Label("重新加载", systemImage: "arrow.clockwise")
                            }
                        } else {
                            ContentUnavailableView(
                                "每周 Bilibili 音乐榜",
                                systemImage: "music.note.list",
                                description: Text("输入关键词也可以直接搜索 B 站音乐。")
                            )
                        }
                    } else {
                        ForEach(Array(viewModel.weeklyChartItems.enumerated()), id: \.element.id) { index, item in
                            RankedMusicRow(
                                rank: index + 1,
                                viewModel: viewModel,
                                item: item,
                                queueContext: viewModel.weeklyChartItems
                            )
                        }
                    }
                } else if viewModel.results.isEmpty {
                    Picker("排序", selection: $viewModel.searchSort) {
                        ForEach(BMusicResultSort.allCases) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: viewModel.searchSort) { _, _ in
                        viewModel.sortLoadedSearchResults()
                    }

                    if viewModel.isSearching {
                        HStack {
                            Spacer()
                            ProgressView("正在加载搜索结果")
                            Spacer()
                        }
                    } else {
                        ContentUnavailableView("没有搜索结果", systemImage: "music.magnifyingglass", description: Text("换个关键词或排序方式试试。"))
                    }
                } else {
                    Picker("排序", selection: $viewModel.searchSort) {
                        ForEach(BMusicResultSort.allCases) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: viewModel.searchSort) { _, _ in
                        viewModel.sortLoadedSearchResults()
                    }

                    Button {
                        Task { await viewModel.playAllSearchResults() }
                    } label: {
                        Label("全部播放", systemImage: "play.fill")
                    }
                    .disabled(viewModel.results.isEmpty)

                    ForEach(viewModel.results) { item in
                        SearchResultRow(viewModel: viewModel, item: item)
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            if let artist = item.artist {
                                Button {
                                    viewModel.toggleFavoriteArtist(artist)
                                } label: {
                                    Label(viewModel.isFavoriteArtist(artist) ? "取消 UP" : "收藏 UP", systemImage: viewModel.isFavoriteArtist(artist) ? "person.crop.circle.badge.minus" : "person.crop.circle.badge.plus")
                                }
                                .tint(.teal)
                            }
                        }
                        .task {
                            await viewModel.loadMoreIfNeeded(current: item)
                        }
                    }

                    if viewModel.isSearching {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
            } header: {
                Text(viewModel.hasSearchContext ? "结果" : "每周 Bilibili 音乐榜")
            } footer: {
                if !viewModel.hasSearchContext, !viewModel.weeklyChartPeriodText.isEmpty {
                    Text(viewModel.weeklyChartPeriodText)
                }
            }
        }
        .listStyle(.insetGrouped)
        .task {
            await viewModel.refreshWeeklyChart()
        }
    }
}



private struct RecommendationCloudView: View {
    let recommendations: [BMusicRecommendation]
    let select: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 9, rowSpacing: 10) {
            ForEach(recommendations) { recommendation in
                Button {
                    select(recommendation.keyword)
                } label: {
                    Text(recommendation.keyword)
                        .font(.system(size: fontSize(for: recommendation), weight: fontWeight(for: recommendation)))
                        .lineLimit(1)
                        .foregroundStyle(styleColor(for: recommendation).opacity(0.92))
                        .padding(.horizontal, horizontalPadding(for: recommendation))
                        .padding(.vertical, verticalPadding(for: recommendation))
                        .background(styleColor(for: recommendation).opacity(0.12), in: Capsule())
                        .background(.ultraThinMaterial, in: Capsule())
                        .rotationEffect(.degrees(rotation(for: recommendation)))
                        .offset(y: yOffset(for: recommendation))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 10)
    }

    private func fontSize(for recommendation: BMusicRecommendation) -> CGFloat {
        let scores = recommendations.map(\.score)
        let minScore = scores.min() ?? recommendation.score
        let maxScore = scores.max() ?? recommendation.score
        guard maxScore > minScore else {
            return 18
        }
        let ratio = CGFloat(recommendation.score - minScore) / CGFloat(maxScore - minScore)
        return 14 + ratio * 18
    }

    private func fontWeight(for recommendation: BMusicRecommendation) -> Font.Weight {
        recommendation.score >= (recommendations.map(\.score).max() ?? recommendation.score) - 1 ? .semibold : .regular
    }

    private func horizontalPadding(for recommendation: BMusicRecommendation) -> CGFloat {
        fontSize(for: recommendation) > 24 ? 16 : 11
    }

    private func verticalPadding(for recommendation: BMusicRecommendation) -> CGFloat {
        fontSize(for: recommendation) > 24 ? 9 : 7
    }

    private func styleColor(for recommendation: BMusicRecommendation) -> Color {
        let colors: [Color] = [.pink, .teal, .indigo, .orange, .green, .cyan]
        return colors[abs(recommendation.keyword.stableHash) % colors.count]
    }

    private func rotation(for recommendation: BMusicRecommendation) -> Double {
        Double((abs(recommendation.keyword.stableHash) % 9) - 4) * 0.8
    }

    private func yOffset(for recommendation: BMusicRecommendation) -> CGFloat {
        CGFloat((abs(recommendation.keyword.stableHash / 7) % 7) - 3)
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let layout = computeLayout(proposal: proposal, subviews: subviews)
        return layout.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = computeLayout(proposal: proposal, subviews: subviews)
        for (index, origin) in layout.origins.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(layout.sizes[index])
            )
        }
    }

    private func computeLayout(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, origins: [CGPoint], sizes: [CGSize]) {
        let maxWidth = proposal.width ?? 320
        var origins: [CGPoint] = []
        var sizes: [CGSize] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }

            origins.append(CGPoint(x: x, y: y))
            sizes.append(size)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x - spacing)
        }

        return (
            CGSize(width: min(maxWidth, usedWidth), height: y + rowHeight),
            origins,
            sizes
        )
    }
}

private enum LibrarySection: String {
    case playlists = "歌单"
    case following = "UP 主"
}

private struct LibraryScreen: View {
    @ObservedObject var viewModel: BMusicViewModel
    let section: LibrarySection
    @State private var showNewPlaylist = false
    @State private var newPlaylistName = ""
    @State private var renamedPlaylistName = ""
    @State private var playlistToRename: BMusicPlaylist?

    var body: some View {
        List {
            if section == .following {
                UPArtistSearchContent(viewModel: viewModel)
            }
            LibraryHomeContent(
                viewModel: viewModel,
                selectedSection: section,
                showNewPlaylist: $showNewPlaylist,
                newPlaylistName: $newPlaylistName,
                renamePlaylist: { playlist in
                    renamedPlaylistName = playlist.name
                    playlistToRename = playlist
                }
            )
        }
        .listStyle(.insetGrouped)
        .navigationTitle(section.rawValue)
        .navigationBarTitleDisplayMode(.large)
        .alert("新建播放列表", isPresented: $showNewPlaylist) {
            TextField("名称", text: $newPlaylistName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                viewModel.createPlaylist(named: newPlaylistName)
            }
        } message: {
            Text("给这个列表起个名字。")
        }
        .alert("重命名播放列表", isPresented: Binding(
            get: { playlistToRename != nil },
            set: { if !$0 { playlistToRename = nil } }
        )) {
            TextField("名称", text: $renamedPlaylistName)
            Button("取消", role: .cancel) { playlistToRename = nil }
            Button("保存") {
                if let playlist = playlistToRename {
                    viewModel.renamePlaylist(playlist.id, to: renamedPlaylistName)
                }
                playlistToRename = nil
            }
            .disabled(renamedPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

private struct UPArtistSearchContent: View {
    @ObservedObject var viewModel: BMusicViewModel
    @State private var text = ""
    @State private var submittedQuery = ""
    @State private var results: [BiliUserSearchResult] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var nextPage = 1
    @State private var hasMore = false
    @State private var requestID = UUID()
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    var body: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索 B 站 UP 主", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($isFocused)
                    .onSubmit { startSearch() }
                if !text.isEmpty {
                    Button { clearSearch() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("清除 UP 主搜索")
                }
                Button { startSearch() } label: {
                    Text("搜索")
                }
                .buttonStyle(.borderless)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
            }
        }
        .onChange(of: text) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { clearSearch() }
        }
        .onDisappear { cancelSearch() }

        if !submittedQuery.isEmpty {
            Section {
                ForEach(results) { user in
                    let artist = BMusicArtist(id: user.id, name: user.name.cleanedHTML())
                    let followed = viewModel.isFavoriteArtist(artist)
                    HStack(spacing: 12) {
                        NavigationLink {
                            ArtistDetailScreen(viewModel: viewModel, artist: artist)
                        } label: {
                            HStack(spacing: 10) {
                                CachedRemoteImage(url: user.avatarURL) {
                                    Image(systemName: "person.crop.circle.fill")
                                        .resizable()
                                        .foregroundStyle(.secondary)
                                }
                                .frame(width: 40, height: 40)
                                .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(artist.name)
                                        .font(.body)
                                        .lineLimit(2)
                                    Text(user.followerCountText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("UID \(String(artist.id))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button(followed ? "已关注" : "关注") {
                            viewModel.addFavoriteArtist(artist)
                        }
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                        .frame(minWidth: 60, minHeight: 40)
                        .disabled(followed)
                        .accessibilityLabel("\(artist.name)，\(followed ? "已关注" : "关注")")
                    }
                }
                if isSearching {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在搜索 UP 主")
                            .foregroundStyle(.secondary)
                    }
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                    Button("重试") { startSearch(loadMore: !results.isEmpty) }
                } else if results.isEmpty {
                    Text("没有找到相关 UP 主，换个关键词试试。")
                        .foregroundStyle(.secondary)
                } else if hasMore {
                    Button("加载更多 UP 主") { startSearch(loadMore: true) }
                }
            } header: {
                HStack {
                    Text("“\(submittedQuery)”的搜索结果")
                        .lineLimit(2)
                    Spacer()
                    Button("收起") { clearSearch() }
                        .font(.caption)
                }
            } footer: {
                Text("关注后保存到本 App 的“我的关注”，不会更改 B 站账号的关注。")
            }
        }
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        requestID = UUID()
        isSearching = false
    }

    private func clearSearch() {
        cancelSearch()
        text = ""
        submittedQuery = ""
        results = []
        errorMessage = nil
        hasMore = false
        nextPage = 1
    }

    private func startSearch(loadMore: Bool = false) {
        let keyword = (loadMore ? submittedQuery : text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        cancelSearch()
        if !loadMore {
            submittedQuery = keyword
            results = []
            nextPage = 1
            hasMore = false
        }
        isFocused = false
        isSearching = true
        errorMessage = nil
        let id = requestID
        let page = nextPage
        searchTask = Task { @MainActor in
            do {
                let response = try await viewModel.searchBilibiliArtists(keyword: keyword, page: page)
                guard !Task.isCancelled, requestID == id else { return }
                let existing = Set(results.map(\.id))
                results.append(contentsOf: response.users.filter { !existing.contains($0.id) })
                nextPage = page + 1
                hasMore = response.hasMore
                isSearching = false
            } catch {
                guard !Task.isCancelled, requestID == id else { return }
                isSearching = false
                if !error.isCancellation { errorMessage = error.localizedDescription }
            }
        }
    }
}

private struct LibraryHomeContent: View {
    @ObservedObject var viewModel: BMusicViewModel
    let selectedSection: LibrarySection
    @Binding var showNewPlaylist: Bool
    @Binding var newPlaylistName: String
    let renamePlaylist: (BMusicPlaylist) -> Void

    var body: some View {
        switch selectedSection {
        case .playlists:
            Section("播放列表") {
                NavigationLink {
                    FavoritePlaylistDetailScreen(viewModel: viewModel)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("我的收藏")
                            .font(.body)
                        Text("\(viewModel.favorites.count) 首")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if !viewModel.playlists.isEmpty {
                    ForEach(viewModel.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailScreen(viewModel: viewModel, playlistID: playlist.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(playlist.name)
                                    .font(.body)
                                Text("\(playlist.items.count) 首")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contextMenu {
                            Button("重命名", systemImage: "pencil") {
                                renamePlaylist(playlist)
                            }
                        }
                    }
                    .onDelete { offsets in
                        viewModel.deletePlaylists(at: offsets)
                    }
                }

                Button {
                    newPlaylistName = ""
                    showNewPlaylist = true
                } label: {
                    Label("新建播放列表", systemImage: "plus")
                }
            }

            if !viewModel.recentlyPlayed.isEmpty {
                Section("最近播放") {
                    ForEach(viewModel.recentlyPlayed) { item in
                        MusicRow(viewModel: viewModel, item: item, queueContext: viewModel.recentlyPlayed)
                    }
                    .onDelete { offsets in
                        viewModel.removeRecentlyPlayed(at: offsets)
                    }
                }
            }
        case .following:
            if viewModel.favoriteArtists.isEmpty {
                ContentUnavailableView("还没有关注 UP 主", systemImage: "person.crop.circle.badge.plus", description: Text("搜索 B 站 UP 主，点击关注即可保存到这里。"))
            } else {
                Section("我的关注") {
                    ForEach(viewModel.favoriteArtists) { artist in
                        NavigationLink {
                            ArtistDetailScreen(viewModel: viewModel, artist: artist)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(artist.name)
                                    .font(.body)
                                Text("UID \(artist.id)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        viewModel.removeFavoriteArtists(at: offsets)
                    }
                }
            }
        }
    }
}

private struct LibrarySearchContent: View {
    @ObservedObject var viewModel: BMusicViewModel
    let query: String
    let results: [BMusicVideo]
    let artists: [BMusicArtist]
    let searchBilibili: (String) -> Void

    var body: some View {
        if results.isEmpty && artists.isEmpty {
            ContentUnavailableView("资料库里没有找到", systemImage: "music.magnifyingglass", description: Text("可以继续搜索 B 站音乐。"))
        }

        if !artists.isEmpty {
            Section("UP 主") {
                ForEach(artists) { artist in
                    NavigationLink {
                        ArtistDetailScreen(viewModel: viewModel, artist: artist)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(artist.name)
                                .font(.body)
                            Text("UID \(artist.id)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }

        if !results.isEmpty {
            Section("音乐") {
                ForEach(results) { item in
                    MusicRow(viewModel: viewModel, item: item)
                }
            }
        }

        Section {
            Button {
                searchBilibili(query)
            } label: {
                Label("在 B 站搜索更多“\(query)”", systemImage: "globe")
            }
        } footer: {
            Text("默认先搜索资料库里的音乐和 UP 主；点这里可以切到首页，显示 B 站搜索内容。")
        }
    }
}

private struct ArtistDetailScreen: View {
    @ObservedObject var viewModel: BMusicViewModel
    let artist: BMusicArtist
    @State private var filterText = ""
    @State private var resultSort: BMusicResultSort = .latest

    private var normalizedFilter: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var body: some View {
        List {
            if let message = viewModel.artistErrorMessages[artist.id] {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }

            let videos = viewModel.artistVideos[artist.id] ?? []
            let filteredVideos = filteredArtistVideos(videos)
            if videos.isEmpty && viewModel.loadingArtistID != artist.id {
                ContentUnavailableView("还没有视频", systemImage: "person.crop.circle", description: Text("下拉刷新或稍后再试。"))
            } else {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("筛选当前列表", text: $filterText)
                        .textInputAutocapitalization(.never)
                    if !filterText.isEmpty {
                        Button {
                            filterText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Picker("排序", selection: $resultSort) {
                    Text(BMusicResultSort.latest.title).tag(BMusicResultSort.latest)
                    Text(BMusicResultSort.mostPlayed.title).tag(BMusicResultSort.mostPlayed)
                }
                .pickerStyle(.segmented)
                .onChange(of: resultSort) { _, newValue in
                    Task { await viewModel.loadArtistVideos(artist, force: true, sort: newValue) }
                }

                Button {
                    Task { await viewModel.playAllArtistVideos(filteredVideos) }
                } label: {
                    Label("全部播放", systemImage: "play.fill")
                }
                .disabled(filteredVideos.isEmpty)

                if filteredVideos.isEmpty {
                    ContentUnavailableView("没有匹配结果", systemImage: "line.3.horizontal.decrease.circle", description: Text("换个关键词试试。"))
                } else {
                    ForEach(filteredVideos) { item in
                        MusicRow(viewModel: viewModel, item: item, queueContext: filteredVideos)
                            .task {
                                if normalizedFilter.isEmpty {
                                    await viewModel.loadMoreArtistVideosIfNeeded(artist, current: item, sort: resultSort)
                                }
                            }
                    }

                    if normalizedFilter.isEmpty, viewModel.isLoadingMoreArtistVideos(artist) {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(artist.name)
        .refreshable {
            await viewModel.loadArtistVideos(artist, force: true, sort: resultSort)
        }
        .task {
            await viewModel.loadArtistVideos(artist, sort: resultSort)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    viewModel.toggleFavoriteArtist(artist)
                } label: {
                    Text(viewModel.isFavoriteArtist(artist) ? "取消收藏" : "收藏")
                }
                .tint(viewModel.isFavoriteArtist(artist) ? .red : .accentColor)
            }
        }
    }

    private func filteredArtistVideos(_ videos: [BMusicVideo]) -> [BMusicVideo] {
        guard !normalizedFilter.isEmpty else {
            return videos
        }

        return videos.filter { item in
            item.title.lowercased().contains(normalizedFilter)
                || item.author.lowercased().contains(normalizedFilter)
        }
    }
}

private struct PlaylistDetailScreen: View {
    @ObservedObject var viewModel: BMusicViewModel
    let playlistID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var detailEditMode: EditMode = .inactive

    private var playlist: BMusicPlaylist? {
        viewModel.playlist(id: playlistID)
    }

    private var isEditing: Bool {
        detailEditMode.isEditing
    }

    var body: some View {
        List {
            if let playlist {
                if playlist.items.isEmpty {
                    ContentUnavailableView("列表为空", systemImage: "music.note.list", description: Text("在歌曲右侧点加号，选择加入这个列表。"))
                } else {
                    ForEach(playlist.items) { item in
                        MusicRow(viewModel: viewModel, item: item, queueContext: playlist.items)
                    }
                    .onDelete { offsets in
                        viewModel.removeItems(fromPlaylist: playlist.id, at: offsets)
                    }
                    .onMove { source, destination in
                        viewModel.moveItems(inPlaylist: playlist.id, from: source, to: destination)
                    }
                }
            } else {
                ContentUnavailableView("播放列表不存在", systemImage: "exclamationmark.triangle", description: Text("它可能已经被删除。"))
            }
        }
        .environment(\.editMode, $detailEditMode)
        .listStyle(.insetGrouped)
        .navigationTitle(playlist?.name ?? "播放列表")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if playlist?.items.isEmpty == false {
                    Button(isEditing ? "取消" : "编辑") {
                        withAnimation {
                            detailEditMode = isEditing ? .inactive : .active
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") {
                    detailEditMode = .inactive
                    dismiss()
                }
            }
        }
        .enableInteractivePopGesture {
            detailEditMode = .inactive
        }
    }
}

private struct FavoritePlaylistDetailScreen: View {
    @ObservedObject var viewModel: BMusicViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var detailEditMode: EditMode = .inactive
    @State private var visibleItems: [BMusicVideo] = []

    private var isEditing: Bool {
        detailEditMode.isEditing
    }

    var body: some View {
        List {
            if visibleItems.isEmpty {
                ContentUnavailableView("列表为空", systemImage: "heart", description: Text("在搜索结果里点心形按钮，就会加入这里。"))
            } else {
                ForEach(visibleItems) { item in
                    MusicRow(viewModel: viewModel, item: item, queueContext: visibleItems)
                }
                .onDelete { offsets in
                    let removedItems = offsets.compactMap { visibleItems.indices.contains($0) ? visibleItems[$0] : nil }
                    visibleItems.remove(atOffsets: offsets)
                    removedItems.forEach { viewModel.removeFavorite($0) }
                }
                .onMove { source, destination in
                    visibleItems.move(fromOffsets: source, toOffset: destination)
                    viewModel.reorderFavorites(toMatch: visibleItems)
                }
            }
        }
        .environment(\.editMode, $detailEditMode)
        .listStyle(.insetGrouped)
        .navigationTitle("我的收藏")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !visibleItems.isEmpty {
                    Button(isEditing ? "取消" : "编辑") {
                        withAnimation {
                            detailEditMode = isEditing ? .inactive : .active
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") {
                    detailEditMode = .inactive
                    dismiss()
                }
            }
        }
        .onAppear {
            visibleItems = viewModel.favorites
        }
        .enableInteractivePopGesture {
            detailEditMode = .inactive
        }
    }
}

private extension View {
    func enableInteractivePopGesture(onBegin: @escaping () -> Void = {}) -> some View {
        background(InteractivePopGestureEnabler(onBegin: onBegin).frame(width: 0, height: 0))
    }
}

struct InteractivePopGestureEnabler: UIViewControllerRepresentable {
    let onBegin: () -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        DispatchQueue.main.async {
            context.coordinator.attach(to: controller.navigationController)
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        context.coordinator.onBegin = onBegin
        DispatchQueue.main.async {
            context.coordinator.attach(to: uiViewController.navigationController)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onBegin: onBegin)
    }

    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: Coordinator) {
        coordinator.deactivate()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onBegin: () -> Void
        private weak var navigationController: UINavigationController?
        private var originalDelegate: UIGestureRecognizerDelegate?
        private var isActive = true

        init(onBegin: @escaping () -> Void) {
            self.onBegin = onBegin
        }

        func attach(to navigationController: UINavigationController?) {
            guard isActive, let navigationController,
                  self.navigationController !== navigationController
            else {
                return
            }
            detach()
            self.navigationController = navigationController
            originalDelegate = navigationController.interactivePopGestureRecognizer?.delegate
            navigationController.interactivePopGestureRecognizer?.delegate = self
            navigationController.interactivePopGestureRecognizer?.isEnabled = true
        }

        func deactivate() {
            isActive = false
            detach()
        }

        private func detach() {
            guard let gesture = navigationController?.interactivePopGestureRecognizer else { return }
            if gesture.delegate === self {
                var previous = originalDelegate
                while let coordinator = previous as? Coordinator, !coordinator.isActive {
                    previous = coordinator.originalDelegate
                }
                gesture.delegate = previous
                originalDelegate = nil
            }
            navigationController = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isActive, let navigationController,
                  navigationController.viewControllers.count > 1
            else {
                return false
            }

            onBegin()
            return originalDelegate?.gestureRecognizerShouldBegin?(gestureRecognizer) ?? true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            originalDelegate?.gestureRecognizer?(gestureRecognizer, shouldRecognizeSimultaneouslyWith: otherGestureRecognizer) ?? false
        }
    }
}

private struct VideoPartsScreen: View {
    @ObservedObject var viewModel: BMusicViewModel
    @State private var showPlaylistPicker = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !viewModel.selectsPartForNextPlayback {
                        Button {
                            if let first = viewModel.selectedVideoParts.first {
                                Task { await viewModel.playSelectedPart(first) }
                            }
                        } label: {
                            Label("全部播放", systemImage: "play.fill")
                        }
                    }
                    Button {
                        viewModel.preparePartsPlaylistPicker(viewModel.selectedVideoParts)
                        showPlaylistPicker = true
                    } label: {
                        Label("全部加入播放列表", systemImage: "text.badge.plus")
                    }
                } header: {
                    Text(viewModel.selectedVideoParts.first?.videoTitle ?? "")
                }
                Section("共 \(viewModel.selectedVideoParts.count) P") {
                    ForEach(viewModel.selectedVideoParts) { item in
                        HStack(spacing: 8) {
                            Text("P\(item.partNumber ?? 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 32)
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.caption)
                                .frame(width: 16)
                                .opacity(viewModel.isCurrentVideoPart(item) ? 1 : 0)
                            VideoRow(
                                item: item,
                                isCurrent: viewModel.isCurrentVideoPart(item),
                                favoriteSystemImage: viewModel.isFavorite(item) ? "heart.fill" : "heart"
                            ) {
                                Task { await viewModel.playSelectedPart(item) }
                            } favoriteAction: {
                                viewModel.toggleFavorite(item)
                            } addAction: {
                                viewModel.preparePartsPlaylistPicker([item])
                                showPlaylistPicker = true
                            }
                        }
                        .contextMenu {
                            Button {
                                viewModel.playNextInQueue(item)
                                viewModel.showVideoParts = false
                            } label: {
                                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(viewModel.selectsPartForNextPlayback ? "选择下一首" : "选集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { viewModel.showVideoParts = false }
                }
            }
            .sheet(isPresented: $showPlaylistPicker) {
                NavigationStack {
                    PlaylistPickerScreen(viewModel: viewModel)
                        .navigationTitle("加入播放列表")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") { showPlaylistPicker = false }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }
}

private struct PlaylistPickerScreen: View {
    @ObservedObject var viewModel: BMusicViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var newPlaylistName = ""

    var body: some View {
        ZStack {
            PlayerDynamicBackground(item: viewModel.playlistPickerItem ?? viewModel.currentItem)

            List {
                if viewModel.playlistPickerItems.count > 1 {
                    Section {
                        Label("已选择 \(viewModel.playlistPickerItems.count) 首", systemImage: "music.note.list")
                    }
                    .listRowBackground(PlaylistPickerRowBackground())
                } else if let item = viewModel.playlistPickerItem {
                    Section {
                        VideoRow(item: item, isCurrent: viewModel.currentItem?.id == item.id, showsPlayButton: false, showsActionButton: false) {
                            Task { await viewModel.play(item) }
                        } addAction: {
                            viewModel.showPlaylistPicker = false
                            dismiss()
                        }
                    }
                    .listRowBackground(PlaylistPickerRowBackground())
                }

                Section("已有播放列表") {
                    Button {
                        viewModel.addPickerItems(toPlaylist: nil)
                        viewModel.showPlaylistPicker = false
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("我的收藏")
                                Text("\(viewModel.favorites.count) 首")
                                    .font(.footnote)
                                    .foregroundStyle(.primary.opacity(0.72))
                            }
                            Spacer()
                            Image(systemName: "heart")
                        }
                        .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(PlaylistPickerRowBackground())

                    ForEach(viewModel.playlists) { playlist in
                        Button {
                            viewModel.addPickerItems(toPlaylist: playlist.id)
                            viewModel.showPlaylistPicker = false
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(playlist.name)
                                    Text("\(playlist.items.count) 首")
                                        .font(.footnote)
                                        .foregroundStyle(.primary.opacity(0.72))
                                }
                                Spacer()
                                Image(systemName: "plus")
                            }
                            .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(PlaylistPickerRowBackground())
                    }
                }

                Section("新建") {
                    HStack {
                        TextField("播放列表名称", text: $newPlaylistName)
                        Button("创建并加入") {
                            viewModel.createPlaylist(named: newPlaylistName)
                            if let playlist = viewModel.playlists.first {
                                viewModel.addPickerItems(toPlaylist: playlist.id)
                            }
                            newPlaylistName = ""
                            viewModel.showPlaylistPicker = false
                            dismiss()
                        }
                        .disabled(newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .listRowBackground(PlaylistPickerRowBackground())
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.clear)
        }
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

private struct PlaylistPickerRowBackground: View {
    var body: some View {
        Color.white
            .opacity(0.14)
            .background(.ultraThinMaterial)
    }
}

private struct SettingsScreen: View {
    private enum DestructiveAction: Identifiable {
        case clearRecentList
        case clearRecentCache
        case clearAllCache
        case clearTemporaryFiles

        var id: String {
            switch self {
            case .clearRecentList: "clearRecentList"
            case .clearRecentCache: "clearRecentCache"
            case .clearAllCache: "clearAllCache"
            case .clearTemporaryFiles: "clearTemporaryFiles"
            }
        }

        var title: String {
            switch self {
            case .clearRecentList: "清空最近播放列表"
            case .clearRecentCache: "清理最近播放缓存"
            case .clearAllCache: "清理全部音频缓存"
            case .clearTemporaryFiles: "清理临时播放文件"
            }
        }

        var message: String {
            switch self {
            case .clearRecentList:
                "这会清空资料库中的最近播放记录，并整理相关缓存。"
            case .clearRecentCache:
                "这会清理最近播放 100 首带来的音频缓存，收藏和已选播放列表缓存会保留。"
            case .clearAllCache:
                "这会清理最近播放、我的收藏和播放列表中的全部正式音频缓存，当前播放中的歌曲会暂时保留。"
            case .clearTemporaryFiles:
                "这会清理 tmp 目录中的临时播放文件和陈旧下载残留。"
            }
        }
    }

    @ObservedObject var viewModel: BMusicViewModel
    @State private var showListExporter = false
    @State private var showListImporter = false
    @State private var listExportURLs: [URL] = []
    @State private var backupMessage: String?
    @State private var pendingDestructiveAction: DestructiveAction?

    var body: some View {
        List {
            Section("账号") {
                LabeledContent("登录状态", value: viewModel.hasVerifiedLoginStatus
                    ? (viewModel.isLoggedIn ? viewModel.userDisplayName : "未登录") : "登录状态待验证")
                Button("网页登录") {
                    viewModel.startWebLogin()
                }
                Button(viewModel.isLoggedIn ? "重新登录" : "扫码登录") {
                    viewModel.showLogin = true
                }
                if viewModel.isLoggedIn {
                    Button("退出登录", role: .destructive) {
                        Task { await viewModel.logout() }
                    }
                }
            }

            Section {
                LabeledContent("当前状态", value: viewModel.playbackStateText)
                LabeledContent("播放模式", value: viewModel.playbackMode.title)
                LabeledContent("播放来源", value: "Bilibili")
                Toggle("音量平衡", isOn: $viewModel.balancesVolume)
                    .onChange(of: viewModel.balancesVolume) { _, enabled in
                        viewModel.setBalancesVolume(enabled)
                    }
                Picker("均衡器", selection: $viewModel.equalizerPreset) {
                    ForEach(BMusicEqualizerPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .onChange(of: viewModel.equalizerPreset) { _, preset in
                    viewModel.setEqualizerPreset(preset)
                }
            } header: {
                Text("播放")
            } footer: {
                Text("音量平衡会分析本地音频响度并自动调整播放增益。均衡器预设切换后即时生效。")
            }

            Section("资料库") {
                LabeledContent("收藏", value: "\(viewModel.favorites.count) 首")
                LabeledContent("最近播放", value: "\(viewModel.recentlyPlayed.count) 首")
                LabeledContent("播放列表", value: "\(viewModel.playlists.count) 个")
                LabeledContent("收藏 UP 主", value: "\(viewModel.favoriteArtists.count) 个")
                if !viewModel.recentlyPlayed.isEmpty {
                    Button("清空最近播放列表", role: .destructive) {
                        pendingDestructiveAction = .clearRecentList
                    }
                }
            }

            Section {
                LabeledContent("音频缓存", value: viewModel.audioCacheSizeText)

                Toggle("缓存最近播放 100 首", isOn: $viewModel.cachesRecentPlays)
                    .onChange(of: viewModel.cachesRecentPlays) { _, enabled in
                        viewModel.setCachesRecentPlays(enabled)
                    }

                Toggle("缓存我的收藏", isOn: $viewModel.cachesFavorites)
                    .onChange(of: viewModel.cachesFavorites) { _, enabled in
                        viewModel.setCachesFavorites(enabled)
                    }
                    .disabled(viewModel.favorites.isEmpty)

                if !viewModel.playlists.isEmpty {
                    ForEach(viewModel.playlists) { playlist in
                        Toggle("\(playlist.name)（\(playlist.items.count) 首）", isOn: Binding(
                            get: { viewModel.isPlaylistCached(playlist.id) },
                            set: { viewModel.setPlaylist(playlist.id, cached: $0) }
                        ))
                    }
                }

                if !viewModel.audioCacheStatusText.isEmpty {
                    Text(viewModel.audioCacheStatusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Button {
                    viewModel.warmConfiguredAudioCache()
                } label: {
                    Label("立即缓存已选择列表", systemImage: "arrow.down.circle")
                }
                .disabled(!viewModel.hasConfiguredAudioCacheLists)

                Button("清理最近播放缓存", role: .destructive) {
                    pendingDestructiveAction = .clearRecentCache
                }

                Button("清理全部音频缓存", role: .destructive) {
                    pendingDestructiveAction = .clearAllCache
                }

                Button("清理临时播放文件", role: .destructive) {
                    pendingDestructiveAction = .clearTemporaryFiles
                }
            } header: {
                Text("缓存")
            } footer: {
                Text("默认保留最近播放的 100 首。勾选我的收藏或播放列表后，会后台缓存其中全部音乐；取消勾选后，歌曲仍可能因最近播放继续保留。")
            }

            Section("备份与恢复") {
                Button {
                    prepareListExport()
                } label: {
                    Label("导出列表备份", systemImage: "square.and.arrow.up")
                }
                .disabled(viewModel.favorites.isEmpty && viewModel.playlists.isEmpty)

                Button {
                    showListImporter = true
                } label: {
                    Label("导入列表备份", systemImage: "square.and.arrow.down")
                }

                Text("每个列表会导出为一个独立 JSON 文件。导入时可以多选文件批量恢复。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("关于") {
                LabeledContent("应用", value: "B-Music")
                LabeledContent("版本", value: viewModel.appVersionText)
            }
        }
        .listStyle(.insetGrouped)
        .alert(
            pendingDestructiveAction?.title ?? "确认操作",
            isPresented: Binding(
                get: { pendingDestructiveAction != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingDestructiveAction = nil
                    }
                }
            ),
            presenting: pendingDestructiveAction
        ) { action in
            Button(action.title, role: .destructive) {
                performDestructiveAction(action)
                pendingDestructiveAction = nil
            }
            Button("取消", role: .cancel) {
                pendingDestructiveAction = nil
            }
        } message: { action in
            Text(action.message)
        }
        .sheet(isPresented: $showListExporter, onDismiss: {
            BMusicListBackupFiles.remove(listExportURLs)
            listExportURLs = []
        }) {
            BMusicDocumentExporter(urls: listExportURLs) { result in
                showListExporter = false
                switch result {
                case .success(let count):
                    if count > 0 {
                        backupMessage = "已导出 \(count) 个列表备份文件。"
                    }
                case .failure(let error):
                    backupMessage = "导出失败：\(error.localizedDescription)"
                }
            }
        }
        .fileImporter(
            isPresented: $showListImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: true
        ) { result in
            handleListImport(result)
        }
        .alert("备份与恢复", isPresented: Binding(
            get: { backupMessage != nil },
            set: { if !$0 { backupMessage = nil } }
        )) {
            Button("好") {
                backupMessage = nil
            }
        } message: {
            Text(backupMessage ?? "")
        }
    }

    private func performDestructiveAction(_ action: DestructiveAction) {
        switch action {
        case .clearRecentList:
            viewModel.clearRecentlyPlayed()
        case .clearRecentCache:
            viewModel.clearRecentPlayAudioCache()
        case .clearAllCache:
            viewModel.clearAllAudioCache()
        case .clearTemporaryFiles:
            viewModel.clearTemporaryPlaybackFiles()
        }
    }

    private func prepareListExport() {
        do {
            listExportURLs = try viewModel.makeListBackupFiles()
            showListExporter = !listExportURLs.isEmpty
            if listExportURLs.isEmpty {
                backupMessage = "没有可以导出的列表。"
            }
        } catch {
            backupMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    private func handleListImport(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            let summary = try viewModel.importListBackups(from: urls)
            var message = "已导入 \(summary.importedFiles) 个文件。我的收藏：\(summary.restoredFavorites ? "已恢复" : "未包含")；播放列表：更新 \(summary.updatedPlaylists) 个，新建 \(summary.createdPlaylists) 个。"
            if summary.failedFiles > 0 {
                message += "有 \(summary.failedFiles) 个文件未能识别。"
            }
            backupMessage = message
        } catch {
            backupMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}

private struct BMusicDocumentExporter: UIViewControllerRepresentable {
    let urls: [URL]
    let completion: (Result<Int, Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(completion: completion)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (Result<Int, Error>) -> Void

        init(completion: @escaping (Result<Int, Error>) -> Void) {
            self.completion = completion
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            completion(.success(0))
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            completion(.success(urls.count))
        }
    }
}

private struct LoginScreen: View {
    @ObservedObject var viewModel: BMusicViewModel

    var body: some View {
        List {
            Section {
                VStack(spacing: 16) {
                    if let image = viewModel.loginQRImage {
                        Image(uiImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 220, height: 220)
                            .accessibilityLabel("登录二维码")
                    } else if viewModel.isPreparingLogin {
                        ProgressView()
                            .frame(width: 220, height: 220)
                    } else {
                        Image(systemName: "qrcode")
                            .font(.system(size: 88))
                            .foregroundStyle(.secondary)
                            .frame(width: 220, height: 220)
                    }

                    Text(viewModel.loginMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button(viewModel.loginQRImage == nil ? "生成二维码" : "刷新二维码") {
                        Task { await viewModel.startLogin() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isPreparingLogin)

                    Button("改用网页登录") {
                        viewModel.startWebLogin()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical)
            }

            if viewModel.isLoggedIn {
                Section {
                    Label("已登录：\(viewModel.userDisplayName)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
        }
        .listStyle(.insetGrouped)
        .task {
            if !viewModel.isLoggedIn && viewModel.loginQRImage == nil {
                await viewModel.startLogin()
            }
        }
    }
}

private struct WebLoginScreen: View {
    @ObservedObject var viewModel: BMusicViewModel

    var body: some View {
        VStack(spacing: 0) {
            WebLoginView { cookie in
                viewModel.handleWebLoginCookie(cookie)
            }

            HStack(spacing: 10) {
                if viewModel.isCompletingWebLogin {
                    ProgressView()
                }

                Text(viewModel.webLoginMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Spacer()
            }
            .padding()
            .background(.bar)
        }
        .ignoresSafeArea(edges: .bottom)
        .onAppear {
            viewModel.webLoginMessage = "请在页面中完成 B 站登录，成功后会自动返回。"
        }
    }
}

private struct WebLoginView: UIViewRepresentable {
    let onCookiesChanged: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCookiesChanged: onCookiesChanged)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        configuration.websiteDataStore.httpCookieStore.add(context.coordinator)

        if let url = URL(string: "https://passport.bilibili.com/login") {
            webView.load(URLRequest(url: url))
        }

        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        private let onCookiesChanged: (String) -> Void

        init(onCookiesChanged: @escaping (String) -> Void) {
            self.onCookiesChanged = onCookiesChanged
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            exportCookies(from: webView)
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            cookieStore.getAllCookies { [onCookiesChanged] cookies in
                let cookie = Self.cookieString(from: cookies)
                guard !cookie.isEmpty else {
                    return
                }

                DispatchQueue.main.async {
                    onCookiesChanged(cookie)
                }
            }
        }

        private func exportCookies(from webView: WKWebView) {
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [onCookiesChanged] cookies in
                let cookie = Self.cookieString(from: cookies)
                guard !cookie.isEmpty else {
                    return
                }

                DispatchQueue.main.async {
                    onCookiesChanged(cookie)
                }
            }
        }

        private static func cookieString(from cookies: [HTTPCookie]) -> String {
            cookies
                .filter { cookie in
                    cookie.domain.contains("bilibili.com") || cookie.domain.contains("biliapi.net")
                }
                .sorted { lhs, rhs in
                    lhs.name < rhs.name
                }
                .map { "\($0.name)=\($0.value)" }
                .joined(separator: "; ")
        }
    }
}

private struct MusicRow: View {
    @ObservedObject var viewModel: BMusicViewModel
    let item: BMusicVideo
    var queueContext: [BMusicVideo]? = nil

    var body: some View {
        VideoRow(
            item: item,
            isCurrent: viewModel.currentItem?.id == item.id,
            actionSystemImage: "plus",
            favoriteSystemImage: viewModel.isFavorite(item) ? "heart.fill" : "heart"
        ) {
            Task {
                if let queueContext {
                    await viewModel.selectVideo(item, in: queueContext)
                } else {
                    await viewModel.selectVideo(item)
                }
            }
        } favoriteAction: {
            viewModel.toggleFavorite(item)
        } addAction: {
            viewModel.showPlaylistPicker(for: item)
        }
        .contextMenu {
            Button {
                Task { await viewModel.selectVideo(item, playNext: true) }
            } label: {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            .disabled(viewModel.currentItem?.id == item.id)
        }
    }
}

private struct SearchResultRow: View {
    @ObservedObject var viewModel: BMusicViewModel
    let item: BMusicVideo

    var body: some View {
        VideoRow(
            item: item,
            isCurrent: viewModel.currentItem?.id == item.id,
            actionSystemImage: "plus",
            favoriteSystemImage: viewModel.isFavorite(item) ? "heart.fill" : "heart"
        ) {
            Task { await viewModel.selectVideo(item, isSearchResult: true) }
        } favoriteAction: {
            viewModel.toggleFavorite(item)
        } addAction: {
            viewModel.showPlaylistPicker(for: item)
        }
        .contextMenu {
            Button {
                Task { await viewModel.selectVideo(item, playNext: true) }
            } label: {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            .disabled(viewModel.currentItem?.id == item.id)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                Task { await viewModel.selectVideo(item, playNext: true) }
            } label: {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            .tint(.teal)
            .disabled(viewModel.currentItem?.id == item.id)
        }
    }
}

private struct RankedMusicRow: View {
    let rank: Int
    @ObservedObject var viewModel: BMusicViewModel
    let item: BMusicVideo
    let queueContext: [BMusicVideo]

    var body: some View {
        HStack(spacing: 10) {
            Text(String(rank))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(rank <= 3 ? .pink : .secondary)
                .frame(width: 24, alignment: .trailing)

            VideoRow(
                item: item,
                isCurrent: viewModel.currentItem?.id == item.id,
                actionSystemImage: "plus",
                showsPlayButton: false,
                favoriteSystemImage: viewModel.isFavorite(item) ? "heart.fill" : "heart"
            ) {
                Task { await viewModel.selectVideo(item, in: queueContext) }
            } favoriteAction: {
                viewModel.toggleFavorite(item)
            } addAction: {
                viewModel.showPlaylistPicker(for: item)
            }
        }
    }
}

private struct VideoRow: View {
    let item: BMusicVideo
    let isCurrent: Bool
    var actionSystemImage = "plus"
    var showsPlayButton = false
    var showsActionButton = true
    var favoriteSystemImage: String? = nil
    let playAction: () -> Void
    var favoriteAction: (() -> Void)? = nil
    let addAction: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            CachedRemoteImage(url: item.coverURL) {
                Image(systemName: "music.note")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 54, height: 38)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline)
                    .lineLimit(2)
                Text(item.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if showsPlayButton {
                Button(action: playAction) {
                    Image(systemName: isCurrent ? "speaker.wave.2.fill" : "play.circle")
                        .font(.body)
                }
                .buttonStyle(.plain)
            }

            if let favoriteSystemImage, let favoriteAction {
                Button(action: favoriteAction) {
                    Image(systemName: favoriteSystemImage)
                        .font(.body)
                        .foregroundStyle(.pink)
                }
                .buttonStyle(.plain)
            }

            if showsActionButton {
                Button(action: addAction) {
                    Image(systemName: actionSystemImage)
                        .font(.body)
                }
                .buttonStyle(.plain)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: playAction)
        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
    }
}

private struct MiniPlayer: View {
    @ObservedObject var viewModel: BMusicViewModel

    var body: some View {
        if viewModel.currentItem != nil || viewModel.isResolvingPlayback {
            HStack(spacing: 10) {
                MiniPlayerArtwork(item: viewModel.currentItem)

                VStack(alignment: .leading, spacing: 1) {
                    Text(viewModel.currentItem?.title ?? "准备播放")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(viewModel.currentItem?.author ?? viewModel.playbackDetail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 18) {
                    Button {
                        viewModel.togglePlayPause()
                    } label: {
                        Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                            .font(.body.weight(.semibold))
                            .frame(width: 20, height: 24)
                    }
                    .disabled(viewModel.currentItem == nil && !viewModel.isResolvingPlayback)

                    Button {
                        Task { await viewModel.playNext() }
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.body.weight(.semibold))
                            .frame(width: 22, height: 24)
                    }
                    .disabled(!viewModel.canPlayNext)
                }
                .foregroundStyle(.primary)
            }
            .padding(.leading, 8)
            .padding(.trailing, 14)
            .frame(height: 52)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(.white.opacity(0.24), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.14), radius: 14, y: 4)
            .contentShape(Rectangle())
            .onTapGesture {
                viewModel.showPlayer = true
            }
        }
    }
}

private struct MiniPlayerArtwork: View {
    let item: BMusicVideo?

    var body: some View {
        CachedRemoteImage(url: item?.coverURL) {
            placeholder
        }
        .frame(width: 40, height: 40)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            Rectangle()
                .fill(.quaternary)
            Image(systemName: "music.note")
                .font(.body)
                .foregroundStyle(.secondary)
        }
    }
}

private struct CachedRemoteImage<Placeholder: View>: View {
    let url: URL?
    @ViewBuilder var placeholder: Placeholder
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .task(id: url) {
            await loadImage()
        }
        .onChange(of: url) { _, newURL in
            image = newURL.flatMap { BMusicImageMemoryCache.shared.image(for: $0) }
        }
    }

    private func loadImage() async {
        guard let url else {
            image = nil
            return
        }

        if let cachedImage = BMusicImageMemoryCache.shared.image(for: url) {
            image = cachedImage
            return
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled, let loadedImage = UIImage(data: data) else {
                return
            }
            BMusicImageMemoryCache.shared.insert(loadedImage, for: url)
            image = loadedImage
        } catch {
            image = nil
        }
    }
}

final class BMusicImageMemoryCache {
    static let shared = BMusicImageMemoryCache()

    private let cache = NSCache<NSURL, UIImage>()

    private init() {
        cache.countLimit = 500
        cache.totalCostLimit = 80 * 1024 * 1024
    }

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func insert(_ image: UIImage, for url: URL) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: url as NSURL, cost: cost)
    }
}

private struct PlayerScreen: View {
    @ObservedObject var viewModel: BMusicViewModel
    var isEmbedded = false

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ZStack {
                    PlayerDynamicBackground(item: viewModel.currentItem, extendsIntoSafeArea: !isEmbedded)

                    ScrollView {
                        VStack(spacing: 14) {
                            PlayerNowPlayingSection(
                                viewModel: viewModel,
                                artworkSize: min(proxy.size.width - 64, proxy.size.height * 0.35)
                            )

                            PlayerVideoPartsRow(viewModel: viewModel)

                            if viewModel.showQueueInPlayer {
                                PlayerQueueList(viewModel: viewModel)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, isEmbedded ? 44 : 8)
                        .padding(.bottom, 24)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isEmbedded {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            viewModel.showPlayer = false
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.headline.weight(.semibold))
                        }
                        .accessibilityLabel("收起播放器")
                    }
                }

                if !isEmbedded {
                    ToolbarItem(placement: .principal) {
                        Text("正在播放")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .task(id: viewModel.currentItem?.bvid) {
                await viewModel.loadCurrentVideoParts()
            }
        }
    }
}

private struct PlayerDynamicBackground: View {
    let item: BMusicVideo?
    var extendsIntoSafeArea = true
    @State private var palette = BMusicPlayerPalette.default

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.top, palette.middle, palette.bottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(palette.glow)
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .offset(x: -130, y: -220)

            Circle()
                .fill(palette.accent)
                .frame(width: 260, height: 260)
                .blur(radius: 80)
                .offset(x: 150, y: 220)

            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.54)
        }
        .ignoresSafeArea(extendsIntoSafeArea ? .all : [])
        .task(id: item?.id) {
            await updatePalette()
        }
    }

    private func updatePalette() async {
        guard let url = item?.coverURL else {
            await MainActor.run {
                withAnimation(.easeInOut(duration: 1.25)) {
                    palette = .default
                }
            }
            return
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled, let image = UIImage(data: data) else {
                return
            }
            let nextPalette = await MainActor.run {
                BMusicPlayerPalette(averageColor: image.averageColor ?? .systemGray)
            }
            guard !Task.isCancelled else {
                return
            }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 1.35)) {
                    palette = nextPalette
                }
            }
        } catch {
            await MainActor.run {
                withAnimation(.easeInOut(duration: 1.25)) {
                    palette = .default
                }
            }
        }
    }
}

private struct PlayerVideoPartsRow: View {
    @ObservedObject var viewModel: BMusicViewModel
    @State private var isOpening = false
    @State private var errorMessage: String?

    var body: some View {
        if let item = viewModel.currentItem,
           viewModel.currentVideoParts.count > 1 || item.partNumber != nil {
            VStack(spacing: 0) {
                Button {
                    isOpening = true
                    Task {
                        errorMessage = await viewModel.openCurrentVideoParts()
                        isOpening = false
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "rectangle.stack")
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("视频选集")
                                .font(.subheadline.weight(.semibold))
                            Text(item.videoTitle ?? viewModel.currentVideoParts.first?.videoTitle ?? item.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text(viewModel.currentVideoPartLabel)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isOpening)
                Divider().opacity(0.22)
            }
            .alert("选集加载失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("确定", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }
}

private struct BMusicPlayerPalette {
    var top: Color
    var middle: Color
    var bottom: Color
    var glow: Color
    var accent: Color

    static let `default` = BMusicPlayerPalette(
        top: Color(.systemBackground),
        middle: Color(.secondarySystemBackground),
        bottom: Color(.systemBackground),
        glow: Color(.systemPink).opacity(0.18),
        accent: Color(.systemTeal).opacity(0.12)
    )

    init(top: Color, middle: Color, bottom: Color, glow: Color, accent: Color) {
        self.top = top
        self.middle = middle
        self.bottom = bottom
        self.glow = glow
        self.accent = accent
    }

    init(averageColor: UIColor) {
        let base = averageColor.bMusicAdjusted(saturation: 1.25, brightness: 0.92)
        let soft = averageColor.bMusicAdjusted(saturation: 0.72, brightness: 1.18)
        let deep = averageColor.bMusicAdjusted(saturation: 1.15, brightness: 0.58)
        let bright = averageColor.bMusicAdjusted(saturation: 1.45, brightness: 1.22)

        top = Color(soft).opacity(0.48)
        middle = Color(base).opacity(0.34)
        bottom = Color(deep).opacity(0.42)
        glow = Color(bright).opacity(0.34)
        accent = Color(base).opacity(0.26)
    }
}

private struct PlayerNowPlayingSection: View {
    @ObservedObject var viewModel: BMusicViewModel
    let artworkSize: CGFloat

    var body: some View {
        VStack(spacing: 12) {
            PlayerArtwork(item: viewModel.currentItem, size: artworkSize)
            PlayerTitleBlock(
                viewModel: viewModel,
                title: viewModel.currentItem?.title ?? "还没有播放"
            )
            PlayerFavoriteButton(viewModel: viewModel)
            PlayerProgressBlock(viewModel: viewModel, progress: viewModel.playbackProgress)
            PlayerControls(viewModel: viewModel)
            Text(viewModel.isResolvingPlayback ? viewModel.playbackDetail : viewModel.playbackProgress.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PlayerFavoriteButton: View {
    @ObservedObject var viewModel: BMusicViewModel

    var body: some View {
        if let item = viewModel.currentItem {
            HStack(spacing: 10) {
                Button {
                    viewModel.toggleFavorite(item)
                } label: {
                    Label(viewModel.isFavorite(item) ? "已收藏" : "收藏", systemImage: viewModel.isFavorite(item) ? "heart.fill" : "heart")
                }
                .tint(.pink)

                Button {
                    viewModel.showPlaylistPicker(for: item)
                } label: {
                    Label("加入列表", systemImage: "text.badge.plus")
                }
                .tint(.indigo)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}

private struct PlayerTitleBlock: View {
    @ObservedObject var viewModel: BMusicViewModel
    let title: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.headline.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if let artist = viewModel.currentItem?.artist {
                NavigationLink {
                    ArtistDetailScreen(viewModel: viewModel, artist: artist)
                } label: {
                    Text(artist.name)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
            } else {
                Text(viewModel.playbackStateText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct PlayerProgressBlock: View {
    @ObservedObject var viewModel: BMusicViewModel
    @ObservedObject var progress: BMusicPlaybackProgress
    @State private var scrub = BMusicScrubbingState()

    var body: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(
                get: { scrub.isEditing && !scrub.isCanceled ? scrub.position : progress.position },
                set: {
                    if !scrub.isEditing { scrub.begin(position: progress.position, itemID: viewModel.currentItem?.id) }
                    scrub.update($0)
                }
            ), in: 0...max(progress.duration, 1)) { editing in
                if editing && (!scrub.isEditing || scrub.isCanceled) {
                    scrub.begin(position: progress.position, itemID: viewModel.currentItem?.id)
                } else if !editing, let target = scrub.finish(itemID: viewModel.currentItem?.id) {
                    progress.update(position: target)
                    viewModel.seek(to: target)
                }
            }
            .disabled(progress.duration <= 0)

            HStack {
                Text((scrub.isEditing && !scrub.isCanceled ? scrub.position : progress.position).durationText)
                Spacer()
                Text(progress.duration.durationText)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .onChange(of: viewModel.currentItem?.id) { _, _ in scrub.cancel() }
    }
}

struct BMusicScrubbingState {
    private(set) var isEditing = false
    private(set) var isCanceled = false
    private(set) var position: Double = 0
    private var itemID: String?

    mutating func begin(position: Double, itemID: String?) {
        self.itemID = itemID
        self.position = position
        isEditing = true
        isCanceled = false
    }
    mutating func update(_ position: Double) {
        guard !isCanceled, position.isFinite else { return }
        self.position = max(0, position)
    }
    mutating func cancel() { if isEditing { isCanceled = true } }
    mutating func finish(itemID: String?) -> Double? {
        defer { isEditing = false }
        return isEditing && !isCanceled && self.itemID == itemID && itemID != nil ? position : nil
    }
}

struct BMusicPlaybackRecoveryBudget {
    private(set) var attempts = 0
    private var stableStart: (time: TimeInterval, position: Double)?

    func delay(limit: Int) -> Double? {
        guard attempts < min(3, max(0, limit)) else { return nil }
        return [10, 20, 40][attempts]
    }
    mutating func consumeAttempt() { attempts += 1; stableStart = nil }
    mutating func failed() { stableStart = nil }
    mutating func reset() { attempts = 0; stableStart = nil }
    mutating func recordProgress(position: Double, time: TimeInterval) {
        guard position.isFinite, time.isFinite else { return }
        guard let start = stableStart, position >= start.position else {
            stableStart = (time, position)
            return
        }
        if time - start.time >= 15, position - start.position >= 10 { reset() }
    }
}

private struct PlayerControls: View {
    @ObservedObject var viewModel: BMusicViewModel

    var body: some View {
        HStack(spacing: 28) {
            Button {
                viewModel.cyclePlaybackMode()
            } label: {
                Image(systemName: viewModel.playbackMode.systemImage)
            }
            .accessibilityLabel(viewModel.playbackMode.title)

            Button {
                Task { await viewModel.playPrevious() }
            } label: {
                Image(systemName: "backward.fill")
            }
            .disabled(!viewModel.canPlayPrevious)

            Button {
                viewModel.togglePlayPause()
            } label: {
                Image(systemName: viewModel.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 52))
            }
            .disabled(viewModel.currentItem == nil && !viewModel.isResolvingPlayback)

            Button {
                Task { await viewModel.playNext() }
            } label: {
                Image(systemName: "forward.fill")
            }
            .disabled(!viewModel.canPlayNext)

            Button {
                viewModel.showQueueInPlayer.toggle()
            } label: {
                Image(systemName: "list.bullet")
            }
            .accessibilityLabel("播放队列")
        }
        .font(.title2)
        .buttonStyle(.plain)
    }
}

private struct PlayerQueueSection: View {
    @ObservedObject var viewModel: BMusicViewModel

    var body: some View {
        Section("播放队列") {
            if viewModel.queue.isEmpty {
                ContentUnavailableView("队列为空", systemImage: "music.note.list", description: Text("从搜索结果添加歌曲后，会出现在这里。"))
            } else {
                ForEach(viewModel.playbackQueueDisplayItems) { item in
                    MusicRow(viewModel: viewModel, item: item, queueContext: viewModel.queue)
                }
                .onDelete { offsets in
                    viewModel.removeFromDisplayedQueue(at: offsets)
                }
            }
        }
    }
}

private struct PlayerQueueList: View {
    @ObservedObject var viewModel: BMusicViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("播放队列")
                .font(.headline)

            if viewModel.queue.isEmpty {
                ContentUnavailableView("队列为空", systemImage: "music.note.list", description: Text("从搜索结果添加歌曲后，会出现在这里。"))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(viewModel.playbackQueueDisplayItems) { item in
                        PlayerQueueRow(
                            item: item,
                            isCurrent: viewModel.currentItem?.id == item.id,
                            isFavorite: viewModel.isFavorite(item)
                        ) {
                            Task { await viewModel.play(item, in: viewModel.queue) }
                        } favoriteAction: {
                            viewModel.toggleFavorite(item)
                        } addAction: {
                            viewModel.showPlaylistPicker(for: item)
                        }

                        if item.id != viewModel.playbackQueueDisplayItems.last?.id {
                            Divider()
                                .opacity(0.22)
                                .padding(.leading, 92)
                                .padding(.trailing, 8)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

private struct PlayerQueueRow: View {
    let item: BMusicVideo
    let isCurrent: Bool
    let isFavorite: Bool
    let playAction: () -> Void
    let favoriteAction: () -> Void
    let addAction: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            CachedRemoteImage(url: item.coverURL) {
                Rectangle()
                    .fill(.quaternary)
            }
            .frame(width: 54, height: 38)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline)
                    .lineLimit(2)
                Text(item.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if isCurrent {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.body)
                    .foregroundStyle(.primary)
            }

            Button(action: favoriteAction) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.body)
                    .foregroundStyle(.pink)
            }
            .buttonStyle(.plain)

            Button(action: addAction) {
                Image(systemName: "plus")
                    .font(.body)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: playAction)
        .background(Color.clear)
    }
}

private struct PlayerArtwork: View {
    let item: BMusicVideo?
    let size: CGFloat

    var body: some View {
        CachedRemoteImage(url: item?.coverURL) {
            placeholder
        }
        .frame(width: max(220, size), height: max(220, size))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
    }

    private var placeholder: some View {
        ZStack {
            Rectangle()
                .fill(.quaternary)
            Image(systemName: "music.note")
                .font(.system(size: 72))
                .foregroundStyle(.secondary)
        }
    }
}

@MainActor
final class BMusicPlaybackProgress: ObservableObject {
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var detail = "未播放"

    func update(position: Double? = nil, duration: Double? = nil, isPlaying: Bool? = nil, detail: String? = nil) {
        if let position {
            self.position = position
        }
        if let duration {
            self.duration = duration
        }
        if let detail {
            self.detail = detail
        } else {
            self.detail = "\(self.position.durationText) / \(self.duration.durationText)"
        }
    }

    func reset(detail: String = "未播放") {
        position = 0
        duration = 0
        self.detail = detail
    }
}

@MainActor
final class BMusicViewModel: ObservableObject {
    static let shared = BMusicViewModel()
    @Published var searchText = ""
    @Published var searchSort: BMusicResultSort = .default
    @Published var hasSearchContext = false
    @Published var results: [BMusicVideo] = []
    @Published var queue: [BMusicVideo] = []
    @Published var favorites: [BMusicVideo] = []
    @Published var recentlyPlayed: [BMusicVideo] = []
    @Published var playlists: [BMusicPlaylist] = []
    @Published var favoriteArtists: [BMusicArtist] = []
    @Published var artistVideos: [Int: [BMusicVideo]] = [:]
    @Published var artistErrorMessages: [Int: String] = [:]
    @Published var loadingArtistID: Int?
    @Published var loadingMoreArtistIDs: Set<Int> = []
    @Published var currentItem: BMusicVideo?
    @Published var isSearching = false
    @Published var isResolvingPlayback = false
    @Published var errorMessage = ""
    @Published var isPlaying = false
    @Published var playbackStateText = "空闲"
    @Published var playbackDetail = "未播放"
    @Published var showLogin = false
    @Published var showWebLogin = false
    @Published var isLoggedIn = false
    @Published var hasVerifiedLoginStatus = false
    @Published var loginNotice: String?
    @Published var userDisplayName = "未登录"
    @Published var loginQRImage: UIImage?
    @Published var loginMessage = "使用哔哩哔哩客户端扫码登录。"
    @Published var webLoginMessage = "请在页面中完成 B 站登录，成功后会自动返回。"
    @Published var isPreparingLogin = false
    @Published var isCompletingWebLogin = false
    @Published var showPlayer = false
    @Published var showQueueInPlayer = true
    @Published var playbackMode: BMusicPlaybackMode = .listLoop
    @Published var balancesVolume = true
    @Published var equalizerPreset: BMusicEqualizerPreset = .off
    @Published var showPlaylistPicker = false
    @Published var playlistPickerItem: BMusicVideo?
    @Published var playlistPickerItems: [BMusicVideo] = []
    @Published var showVideoParts = false
    @Published var selectedVideoParts: [BMusicVideo] = []
    @Published private(set) var loadedCurrentVideoParts: [BMusicVideo] = []
    @Published var selectsPartForNextPlayback = false
    @Published var cachesRecentPlays = true
    @Published var cachesFavorites = false
    @Published var cachedPlaylistIDs: Set<UUID> = []
    @Published var audioCacheSizeText = "计算中"
    @Published var audioCacheStatusText = ""
    @Published var weeklyChartItems: [BMusicVideo] = []
    @Published var weeklyChartPeriodText = ""
    @Published var weeklyChartError = ""
    @Published var isLoadingWeeklyChart = false
    @Published var recommendations = BMusicRecommendationStore.fallbackRecommendations
    @Published var recommendationShuffleSeed = 0
    @Published var isLoadingRecommendedKeywords = false
    let playbackProgress = BMusicPlaybackProgress()

    private let cookieStore = CookieStore()
    private lazy var apiClient = BiliApiClient(cookieStore: cookieStore)
    private lazy var loginClient = BiliLoginClient(cookieStore: cookieStore)
    private var audioPlayer: NativeAudioPlayer!
    private let libraryStore: BMusicLibraryStore
    private let cachePreferencesStore = BMusicCachePreferencesStore()
    private let playbackPreferencesStore = BMusicPlaybackPreferencesStore()
    private let recommendationStore = BMusicRecommendationStore()
    private var page = 1
    private var hasMore = true
    private var loginTask: Task<Void, Never>?
    private var lastWebLoginCookie = ""
    private var loginValidationID = UUID()
    private var playbackRequestID = UUID()
    private var videoSelectionRequestID = UUID()
    private var videoPartsCache: [String: [BMusicVideo]] = [:]
    private var videoDetailsCache: [String: BMusicVideo] = [:]
    private var videoPartsTasks: [String: Task<[BMusicVideo], Error>] = [:]
    private var currentQueueIndex: Int?
    private var queueBaseline: [BMusicVideo] = []
    private var activeSearchQueueKeyword: String?
    private var loadedSearchResults: [BMusicVideo] = []
    private var audioCacheTask: Task<Void, Never>?
    private var playbackRecoveryTask: Task<Void, Never>?
    private var playbackRecoveryPosition: Double = 0
    private var playbackFailureMessage: String?
    private var playbackRecoveryBudget = BMusicPlaybackRecoveryBudget()
    private var playbackRecoveryLimit = 3
    private var waitingForPlaybackNetwork = false
    private var playbackNetworkAvailable: Bool?
    private let playbackNetworkMonitor = NWPathMonitor()
    private var nextAudioPrefetchTask: Task<Void, Never>?
    private var prefetchedAudioIDs: Set<String> = []
    private var prefetchingAudioIDs: Set<String> = []
    private var audioPrefetchGeneration = UUID()
    private let artistVideoPageSize = 50
    private var artistVideoPages: [Int: Int] = [:]
    private var artistVideoHasMore: [Int: Bool] = [:]
    private var artistVideoSorts: [Int: BMusicResultSort] = [:]

    var canPlayNext: Bool {
        guard !queue.isEmpty else { return false }
        if playbackMode == .shuffle || playbackMode == .listLoop {
            return queue.count > 1 || currentItem != nil
        }
        guard let currentItem,
              let index = queue.firstIndex(where: { $0.id == currentItem.id })
        else { return false }
        return queue.indices.contains(index + 1)
    }

    var canPlayPrevious: Bool {
        guard !queue.isEmpty else { return false }
        if playbackMode == .shuffle || playbackMode == .listLoop {
            return queue.count > 1 || currentItem != nil
        }
        guard let currentItem,
              let index = queue.firstIndex(where: { $0.id == currentItem.id })
        else { return false }
        return queue.indices.contains(index - 1)
    }

    var hasConfiguredAudioCacheLists: Bool {
        (cachesFavorites && !favorites.isEmpty)
            || playlists.contains { cachedPlaylistIDs.contains($0.id) && !$0.items.isEmpty }
    }

    var playbackQueueDisplayItems: [BMusicVideo] {
        guard !queue.isEmpty else {
            return []
        }

        guard let index = currentQueueDisplayIndex(),
              queue.indices.contains(index)
        else {
            return queue
        }

        return Array(queue[index...]) + Array(queue[..<index])
    }

    var displayRecommendations: [BMusicRecommendation] {
        BMusicRecommendationStore.displayRecommendations(from: recommendations, seed: recommendationShuffleSeed)
    }

    var appVersionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let versionText = version.flatMap { $0.isEmpty ? nil : $0 } ?? "未知"
        let suffix = (Bundle.main.object(forInfoDictionaryKey: "BMusicVersionSuffix") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return suffix.isEmpty ? versionText : "\(versionText) \(suffix)"
    }

    var currentVideoParts: [BMusicVideo] {
        guard loadedCurrentVideoParts.first?.bvid == currentItem?.bvid else { return [] }
        return loadedCurrentVideoParts
    }

    var currentVideoPartLabel: String {
        let part = currentVideoParts.first { isCurrentVideoPart($0) }
        let number = part?.partNumber ?? currentItem?.partNumber ?? 1
        let count = currentVideoParts.count
        return count > 1 ? "P\(number) / 共 \(count) P" : "P\(number)"
    }

    func isCurrentVideoPart(_ part: BMusicVideo) -> Bool {
        guard let current = currentItem, current.bvid == part.bvid else { return false }
        if let cid = current.cid { return cid == part.cid }
        return (current.partNumber ?? 1) == part.partNumber
    }

    func loadCurrentVideoParts() async {
        guard let item = currentItem else {
            loadedCurrentVideoParts = []
            return
        }
        do {
            let parts = try await fetchVideoParts(for: item)
            guard !Task.isCancelled, currentItem?.bvid == item.bvid else { return }
            loadedCurrentVideoParts = parts
        } catch { return }
    }

    func openCurrentVideoParts() async -> String? {
        guard let item = currentItem else { return nil }
        let requestID = UUID()
        videoSelectionRequestID = requestID
        do {
            let parts = try await fetchVideoParts(for: item)
            guard !Task.isCancelled, videoSelectionRequestID == requestID,
                  currentItem?.bvid == item.bvid else { return nil }
            guard parts.count > 1 else { return "这个视频目前没有其他分 P。" }
            loadedCurrentVideoParts = parts
            selectedVideoParts = parts
            selectsPartForNextPlayback = false
            showVideoParts = true
            return nil
        } catch {
            return videoSelectionRequestID == requestID && currentItem?.bvid == item.bvid ? error.localizedDescription : nil
        }
    }

    private func fetchVideoParts(for item: BMusicVideo) async throws -> [BMusicVideo] {
        if let cached = videoPartsCache[item.bvid] { return cached }
        if let pending = videoPartsTasks[item.bvid] { return try await pending.value }
        let task = Task { [self] in
            let response = try await apiClient.request(payload: [
                "contentScriptQuery": "getVideoInfo", "bvid": item.bvid
            ])
            var parent = item
            parent.id = item.bvid
            parent.partNumber = nil
            parent.videoTitle = nil
            guard let detail = BMusicVideo.detail(from: response, fallback: parent) else {
                throw BMusicError.invalidVideo
            }
            let parts = BMusicVideo.parts(from: response, fallback: detail)
            videoDetailsCache[item.bvid] = detail
            videoPartsCache[item.bvid] = parts
            return parts
        }
        videoPartsTasks[item.bvid] = task
        defer { videoPartsTasks[item.bvid] = nil }
        return try await task.value
    }

    init(libraryStore: BMusicLibraryStore = BMusicLibraryStore(), monitorNetwork: Bool = true) {
        self.libraryStore = libraryStore
        audioPlayer = NativeAudioPlayer { [weak self] event, payload in
            Task { @MainActor in
                self?.handleAudioEvent(event, payload: payload)
            }
        }
        restoreLibrary()
        restoreCachePreferences()
        restorePlaybackPreferences()
        refreshAudioCacheSize()
        BMusicListBackupFiles.removeExpired()
        if monitorNetwork {
            playbackNetworkMonitor.pathUpdateHandler = { [weak self] path in
                let available = path.status != .unsatisfied
                Task { @MainActor [weak self] in self?.setPlaybackNetworkAvailable(available) }
            }
            playbackNetworkMonitor.start(queue: DispatchQueue(label: "com.bmusic.playback-network"))
        }
    }

    deinit { playbackNetworkMonitor.cancel(); playbackRecoveryTask?.cancel() }

    func refreshUser() async {
        let requestID = UUID()
        loginValidationID = requestID
        let cookie = cookieStore.read()
        do {
            let response = try await loginClient.fetchUserInfo(cookieOverride: cookie)
            guard !Task.isCancelled, loginValidationID == requestID, cookieStore.read() == cookie else { return }
            let info = (response as? [String: Any])?["info"] as? [String: Any]
            guard let loggedIn = info?["isLogin"] as? Bool else { return }
            let wasLoggedIn = isLoggedIn
            isLoggedIn = loggedIn
            hasVerifiedLoginStatus = true
            userDisplayName = isLoggedIn ? (info?["uname"] as? String ?? "已登录") : "未登录"
            loginNotice = isLoggedIn ? nil : (wasLoggedIn || cookie.contains("SESSDATA=")
                ? "B 站登录已失效，部分功能需要重新登录。"
                : "尚未登录 B 站，部分在线功能可能受限。")
        } catch {
            // A timeout or service failure does not prove that the stored login expired.
            return
        }
    }

    func search(reset: Bool) async {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            return
        }

        if reset {
            hasSearchContext = true
            page = 1
            hasMore = true
            results = []
            loadedSearchResults = []
            activeSearchQueueKeyword = nil
        }
        guard hasMore, !isSearching else {
            return
        }

        isSearching = true
        errorMessage = ""
        defer { isSearching = false }

        do {
            if reset, let bvid = try await apiClient.resolveBVID(from: keyword) {
                try await openDirectVideo(bvid: bvid)
                return
            }

            let response = try await apiClient.search(keyword: keyword, page: page, pageSize: 20, order: searchSort)
            let items = BMusicVideo.videos(from: response)
            let newItems: [BMusicVideo]
            if reset {
                loadedSearchResults = items
                results = sortedSearchResults(loadedSearchResults)
                newItems = items
            } else {
                newItems = items.filter { newItem in
                    !loadedSearchResults.contains(where: { $0.id == newItem.id })
                }
                loadedSearchResults.append(contentsOf: newItems)
                results = sortedSearchResults(loadedSearchResults)
            }
            appendLoadedSearchResultsToActiveQueue(newItems)
            hasMore = !items.isEmpty
            page += 1
        } catch where error.isCancellation {
            return
        } catch {
            errorMessage = error.localizedDescription
            Task { await refreshUser() }
        }
    }

    func playAllSearchResults() async {
        guard let first = results.first else {
            return
        }
        await playSearchResult(first)
    }

    func playSearchResult(_ item: BMusicVideo) async {
        guard !results.isEmpty else {
            await play(item)
            return
        }

        prepareSearchQueue(startingAt: item)
        await play(item)
    }

    func prepareSearchQueue(startingAt item: BMusicVideo) {
        activeSearchQueueKeyword = normalizedSearchKeyword()
        applyQueueContext(results, currentItem: item)
    }

    func sortLoadedSearchResults() {
        guard !results.isEmpty else {
            return
        }

        results = sortedSearchResults(loadedSearchResults.isEmpty ? results : loadedSearchResults)
        if activeSearchQueueKeyword == normalizedSearchKeyword(),
           let currentItem {
            applyQueueContext(results, currentItem: currentItem)
        }
    }

    func refreshRecommendedKeywords(force: Bool = false) async {
        if !force,
           let snapshot = recommendationStore.load(),
           Date().timeIntervalSince(snapshot.updatedAt) < 12 * 60 * 60 {
            recommendations = snapshot.recommendations
            return
        }

        isLoadingRecommendedKeywords = true
        defer { isLoadingRecommendedKeywords = false }

        do {
            let recommendations = try await fetchBilibiliRecommendations()
            if !recommendations.isEmpty {
                self.recommendations = recommendations
                recommendationStore.save(BMusicRecommendationSnapshot(updatedAt: Date(), recommendations: recommendations))
            }
        } catch {
            if let snapshot = recommendationStore.load(), !snapshot.recommendations.isEmpty {
                recommendations = snapshot.recommendations
            } else {
                recommendations = BMusicRecommendationStore.rotatedFallbackRecommendations()
            }
        }
    }

    func shuffleRecommendations() {
        recommendationShuffleSeed += 1
    }

    func refreshWeeklyChart(force: Bool = false) async {
        if isLoadingWeeklyChart || (!force && !weeklyChartItems.isEmpty) {
            return
        }

        isLoadingWeeklyChart = true
        weeklyChartError = ""
        defer { isLoadingWeeklyChart = false }

        do {
            let periodsResponse = try await apiClient.musicToplistPeriods(listType: 1)
            guard let period = BMusicMusicToplistPeriod.latest(from: periodsResponse) else {
                throw BiliApiError.invalidResponse("没有找到可用的音乐榜期数")
            }

            let listResponse = try await apiClient.musicToplistMusicList(listID: period.listID)
            let videos = BMusicVideo.musicToplistVideos(from: listResponse)
            guard !videos.isEmpty else {
                throw BiliApiError.invalidResponse("本期音乐榜为空")
            }

            weeklyChartItems = videos
            weeklyChartPeriodText = period.displayText
        } catch {
            weeklyChartError = error.localizedDescription
        }
    }

    private func fetchBilibiliRecommendations() async throws -> [BMusicRecommendation] {
        let rankingRIDs = [3, 28, 30, 31]
        var weightedKeywords: [BMusicWeightedKeyword] = []

        for rid in rankingRIDs {
            let response = try await apiClient.musicRanking(rid: rid)
            weightedKeywords.append(contentsOf: BMusicRecommendationExtractor.keywords(fromRankingResponse: response))
        }

        let recommendations = BMusicRecommendationExtractor.recommendations(from: weightedKeywords)
        let fallback = BMusicRecommendationStore.rotatedFallbackRecommendations()
        return Array(Self.deduplicatedRecommendations(recommendations + fallback).prefix(40))
    }

    func loadMoreIfNeeded(current item: BMusicVideo) async {
        guard item.id == results.last?.id else {
            return
        }
        await search(reset: false)
    }

    func librarySearchResults(matching query: String) -> [BMusicVideo] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedQuery.isEmpty else {
            return []
        }

        var seen = Set<String>()
        let libraryItems = favorites + recentlyPlayed + playlists.flatMap(\.items)

        return libraryItems.filter { item in
            guard seen.insert(item.id).inserted else {
                return false
            }

            return item.title.lowercased().contains(normalizedQuery)
                || item.author.lowercased().contains(normalizedQuery)
                || item.duration.lowercased().contains(normalizedQuery)
        }
    }

    func libraryArtistSearchResults(matching query: String) -> [BMusicArtist] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedQuery.isEmpty else {
            return []
        }

        let libraryItems = favorites + recentlyPlayed + playlists.flatMap(\.items)
        let artists = favoriteArtists + libraryItems.compactMap(\.artist)
        var seen = Set<Int>()

        return artists.filter { artist in
            guard seen.insert(artist.id).inserted else {
                return false
            }

            return artist.name.lowercased().contains(normalizedQuery)
                || String(artist.id).contains(normalizedQuery)
        }
    }

    func addToQueue(_ item: BMusicVideo) {
        let baseline = queueBaseline.isEmpty ? queue : queueBaseline
        queueBaseline = baseline

        guard !queue.contains(where: { $0.id == item.id }),
              !queueBaseline.contains(where: { $0.id == item.id })
        else {
            return
        }

        queueBaseline.append(item)
        queue.append(item)
        saveLibrary()
    }

    func playNextInQueue(_ item: BMusicVideo) {
        guard currentItem?.id != item.id else { return }

        activeSearchQueueKeyword = nil
        nextAudioPrefetchTask?.cancel()
        nextAudioPrefetchTask = nil
        if queueBaseline.isEmpty {
            queueBaseline = queue
        }

        queue.removeAll { $0.id == item.id }
        queueBaseline.removeAll { $0.id == item.id }
        if let currentItem {
            if !queue.contains(where: { $0.id == currentItem.id }) {
                queue.insert(currentItem, at: 0)
            }
            if !queueBaseline.contains(where: { $0.id == currentItem.id }) {
                queueBaseline.insert(currentItem, at: 0)
            }
        }

        let queueInsertion = currentItem.flatMap { current in
            queue.firstIndex { $0.id == current.id }.map { $0 + 1 }
        } ?? 0
        let baselineInsertion = currentItem.flatMap { current in
            queueBaseline.firstIndex { $0.id == current.id }.map { $0 + 1 }
        } ?? 0
        queue.insert(item, at: queueInsertion)
        queueBaseline.insert(item, at: baselineInsertion)
        syncCurrentQueueIndex()
        saveLibrary()
        maybePrefetchNextAudio(position: playbackProgress.position, duration: playbackProgress.duration)
    }

    func removeFromQueue(_ item: BMusicVideo) {
        queue.removeAll { $0.id == item.id }
        queueBaseline.removeAll { $0.id == item.id }
        if currentItem?.id == item.id {
            cancelPendingPlayback()
            currentItem = nil
            currentQueueIndex = nil
            _ = audioPlayer.stop()
        } else {
            syncCurrentQueueIndex()
        }
        saveLibrary()
    }

    func removeFromQueue(at offsets: IndexSet) {
        let removedIDs = offsets.compactMap { queue.indices.contains($0) ? queue[$0].id : nil }
        queue.remove(atOffsets: offsets)
        queueBaseline.removeAll { removedIDs.contains($0.id) }
        if let currentItem, removedIDs.contains(currentItem.id) {
            cancelPendingPlayback()
            self.currentItem = nil
            currentQueueIndex = nil
            _ = audioPlayer.stop()
        } else {
            syncCurrentQueueIndex()
        }
        saveLibrary()
    }

    func removeFromDisplayedQueue(at offsets: IndexSet) {
        let displayItems = playbackQueueDisplayItems
        let removedIDs = offsets.compactMap { displayItems.indices.contains($0) ? displayItems[$0].id : nil }
        queue.removeAll { removedIDs.contains($0.id) }
        queueBaseline.removeAll { removedIDs.contains($0.id) }
        if let currentItem, removedIDs.contains(currentItem.id) {
            cancelPendingPlayback()
            self.currentItem = nil
            currentQueueIndex = nil
            _ = audioPlayer.stop()
        } else {
            syncCurrentQueueIndex()
        }
        saveLibrary()
    }

    func isFavorite(_ item: BMusicVideo) -> Bool {
        favorites.contains { $0.id == item.id }
    }

    func toggleFavorite(_ item: BMusicVideo) {
        if isFavorite(item) {
            removeFavorite(item)
        } else {
            addFavorite(item)
        }
    }

    func addFavorite(_ item: BMusicVideo) {
        guard !isFavorite(item) else {
            return
        }
        favorites.insert(item, at: 0)
        saveLibrary()
    }

    func removeFavorite(_ item: BMusicVideo) {
        favorites.removeAll { $0.id == item.id }
        saveLibrary()
        pruneAudioCache()
    }

    func removeFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
        saveLibrary()
        pruneAudioCache()
    }

    func replaceFavorites(with importedFavorites: [BMusicVideo]) {
        favorites = Self.deduplicatedVideos(importedFavorites)
        saveLibrary()
        if cachesFavorites {
            warmConfiguredAudioCache()
        }
    }

    func mergeFavorites(from importedFavorites: [BMusicVideo]) -> Int {
        let existingIDs = Set(favorites.map(\.id))
        let importedUniqueFavorites = Self.deduplicatedVideos(importedFavorites)
        let newFavorites = importedUniqueFavorites.filter { !existingIDs.contains($0.id) }
        favorites = newFavorites + favorites
        saveLibrary()
        if cachesFavorites {
            warmConfiguredAudioCache()
        }
        return newFavorites.count
    }

    func reorderFavorites(toMatch orderedItems: [BMusicVideo]) {
        let currentFavoritesByID = Dictionary(uniqueKeysWithValues: favorites.map { ($0.id, $0) })
        var reorderedFavorites = orderedItems.compactMap { currentFavoritesByID[$0.id] }
        let reorderedIDs = Set(reorderedFavorites.map(\.id))
        reorderedFavorites.append(contentsOf: favorites.filter { !reorderedIDs.contains($0.id) })
        favorites = reorderedFavorites
        saveLibrary()
        if cachesFavorites {
            warmConfiguredAudioCache()
        }
    }

    func makeListBackupFiles() throws -> [URL] {
        let backups = listBackups()
        guard !backups.isEmpty else {
            return []
        }

        return try BMusicListBackupFiles.write(backups)
    }

    func importListBackups(from urls: [URL]) throws -> BMusicListImportSummary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var summary = BMusicListImportSummary()

        for url in urls {
            let canAccess = url.startAccessingSecurityScopedResource()
            defer {
                if canAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            do {
                let data = try Data(contentsOf: url)
                let backup = try decoder.decode(BMusicListBackup.self, from: data)
                restoreListBackup(backup, summary: &summary)
                summary.importedFiles += 1
            } catch {
                summary.failedFiles += 1
            }
        }

        saveLibrary()
        if hasConfiguredAudioCacheLists {
            warmConfiguredAudioCache()
        } else {
            pruneAudioCache()
        }
        return summary
    }

    func removeRecentlyPlayed(at offsets: IndexSet) {
        recentlyPlayed.remove(atOffsets: offsets)
        saveLibrary()
        pruneAudioCache()
    }

    func clearRecentlyPlayed() {
        recentlyPlayed = []
        saveLibrary()
        pruneAudioCache()
    }

    func setCachesRecentPlays(_ enabled: Bool) {
        cachesRecentPlays = enabled
        saveCachePreferences()
        pruneAudioCache()
    }

    func setBalancesVolume(_ enabled: Bool) {
        balancesVolume = enabled
        savePlaybackPreferences()
        audioPlayer.setVolumeBalancingEnabled(enabled)
    }

    func setEqualizerPreset(_ preset: BMusicEqualizerPreset) {
        equalizerPreset = preset
        savePlaybackPreferences()
        audioPlayer.setEqualizerPreset(preset)
    }

    func setCachesFavorites(_ enabled: Bool) {
        cachesFavorites = enabled
        saveCachePreferences()
        if enabled {
            warmConfiguredAudioCache()
        } else {
            pruneAudioCache()
        }
    }

    func isPlaylistCached(_ playlistID: UUID) -> Bool {
        cachedPlaylistIDs.contains(playlistID)
    }

    func setPlaylist(_ playlistID: UUID, cached: Bool) {
        if cached {
            cachedPlaylistIDs.insert(playlistID)
        } else {
            cachedPlaylistIDs.remove(playlistID)
        }
        saveCachePreferences()
        if cached {
            warmConfiguredAudioCache()
        } else {
            pruneAudioCache()
        }
    }

    func warmConfiguredAudioCache() {
        let items = configuredAudioCacheItems()
        guard !items.isEmpty else {
            audioCacheStatusText = "还没有选择需要固定缓存的列表。"
            pruneAudioCache()
            return
        }

        audioCacheTask?.cancel()
        audioCacheTask = Task { [weak self, items] in
            guard let self else { return }
            var finished = 0
            var failed = 0

            for item in items {
                if Task.isCancelled {
                    return
                }

                self.audioCacheStatusText = "正在缓存 \(finished + 1)/\(items.count)：\(item.title)"
                do {
                    try await self.cacheAudio(item)
                    finished += 1
                } catch {
                    failed += 1
                }
            }

            if failed > 0 {
                self.audioCacheStatusText = "已缓存 \(finished) 首，\(failed) 首暂时失败。"
            } else {
                self.audioCacheStatusText = "已缓存 \(finished) 首。"
            }
            self.refreshAudioCacheSize()
            self.pruneAudioCache()
        }
    }

    func pruneAudioCache() {
        let keepIDs = audioCacheKeepIDs()
        Task { [weak self, keepIDs] in
            await BMusicAudioCache.shared.prune(keeping: keepIDs)
            let size = await BMusicAudioCache.shared.sizeInBytes()
            await MainActor.run {
                self?.audioCacheSizeText = size.bMusicByteSizeText
            }
        }
    }

    func clearRecentPlayAudioCache() {
        resetAudioPrefetch()
        let recentIDs = Set(recentlyPlayed.prefix(100).map(\.id))
        guard !recentIDs.isEmpty else {
            audioCacheStatusText = "最近播放里没有可清理的音频缓存。"
            return
        }

        let protectedIDs = configuredAudioCacheIDs().union(currentItem.map { Set([$0.id]) } ?? [])
        Task { [weak self, recentIDs, protectedIDs] in
            let cachedIDs = await BMusicAudioCache.shared.cachedIDs()
            let keepIDs = cachedIDs.subtracting(recentIDs.subtracting(protectedIDs))
            await BMusicAudioCache.shared.prune(keeping: keepIDs)
            let size = await BMusicAudioCache.shared.sizeInBytes()
            await MainActor.run {
                self?.audioCacheSizeText = size.bMusicByteSizeText
                self?.audioCacheStatusText = "已清理最近播放缓存，收藏和已选播放列表缓存已保留。"
            }
        }
    }

    func clearAllAudioCache() {
        resetAudioPrefetch()
        audioCacheTask?.cancel()
        let keepIDs = currentItem.map { Set([$0.id]) } ?? []
        Task { [weak self, keepIDs] in
            await BMusicAudioCache.shared.clear(keeping: keepIDs)
            let size = await BMusicAudioCache.shared.sizeInBytes()
            await MainActor.run {
                self?.audioCacheSizeText = size.bMusicByteSizeText
                self?.audioCacheStatusText = keepIDs.isEmpty ? "全部音频缓存已清理。" : "全部音频缓存已清理，当前播放中的歌曲暂时保留。"
            }
        }
    }

    private func resetAudioPrefetch() {
        audioPrefetchGeneration = UUID()
        nextAudioPrefetchTask?.cancel()
        nextAudioPrefetchTask = nil
        prefetchedAudioIDs.removeAll()
        prefetchingAudioIDs.removeAll()
    }

    func clearTemporaryPlaybackFiles() {
        Task { [weak self] in
            let result = NativeAudioPlayer.removeStaleTemporaryAudio()
            await MainActor.run {
                if result.deletedFiles == 0 {
                    self?.audioCacheStatusText = "没有需要清理的临时播放文件。"
                } else {
                    self?.audioCacheStatusText = "已清理 \(result.deletedFiles) 个临时播放文件，释放 \(result.deletedBytes.bMusicByteSizeText)。"
                }
            }
        }
    }

    func refreshAudioCacheSize() {
        Task { [weak self] in
            let size = await BMusicAudioCache.shared.sizeInBytes()
            await MainActor.run {
                self?.audioCacheSizeText = size.bMusicByteSizeText
            }
        }
    }

    func isFavoriteArtist(_ artist: BMusicArtist) -> Bool {
        favoriteArtists.contains { $0.id == artist.id }
    }

    func searchBilibiliArtists(keyword: String, page: Int) async throws -> BiliUserSearchPage {
        try await apiClient.searchUsers(keyword: keyword, page: page)
    }

    func toggleFavoriteArtist(_ artist: BMusicArtist) {
        if isFavoriteArtist(artist) {
            removeFavoriteArtist(artist)
        } else {
            addFavoriteArtist(artist)
        }
    }

    func addFavoriteArtist(_ artist: BMusicArtist) {
        guard !isFavoriteArtist(artist) else {
            return
        }
        favoriteArtists.insert(artist, at: 0)
        saveLibrary()
    }

    func removeFavoriteArtist(_ artist: BMusicArtist) {
        favoriteArtists.removeAll { $0.id == artist.id }
        saveLibrary()
    }

    func removeFavoriteArtists(at offsets: IndexSet) {
        let removedIDs = offsets.compactMap { favoriteArtists.indices.contains($0) ? favoriteArtists[$0].id : nil }
        favoriteArtists.remove(atOffsets: offsets)
        for id in removedIDs {
            artistVideos[id] = nil
            artistErrorMessages[id] = nil
            artistVideoPages[id] = nil
            artistVideoHasMore[id] = nil
            artistVideoSorts[id] = nil
            loadingMoreArtistIDs.remove(id)
        }
        saveLibrary()
    }

    func loadArtistVideos(_ artist: BMusicArtist, force: Bool = false, sort: BMusicResultSort = .latest) async {
        if !force,
           artistVideoSorts[artist.id] == sort,
           artistVideos[artist.id]?.isEmpty == false {
            return
        }
        artistVideoPages[artist.id] = nil
        artistVideoHasMore[artist.id] = nil
        artistVideoSorts[artist.id] = sort
        loadingMoreArtistIDs.remove(artist.id)
        loadingArtistID = artist.id
        artistErrorMessages[artist.id] = nil
        defer {
            if loadingArtistID == artist.id {
                loadingArtistID = nil
            }
        }

        do {
            let response = try await apiClient.spaceVideos(mid: artist.id, page: 1, pageSize: artistVideoPageSize, order: sort)
            let videos = BMusicVideo.spaceVideos(from: response, artist: artist)
            artistVideos[artist.id] = videos
            artistVideoPages[artist.id] = 1
            artistVideoSorts[artist.id] = sort
            artistVideoHasMore[artist.id] = videos.count == artistVideoPageSize
        } catch where error.isCancellation {
            return
        } catch {
            artistErrorMessages[artist.id] = error.localizedDescription
            Task { await refreshUser() }
        }
    }

    func loadMoreArtistVideosIfNeeded(_ artist: BMusicArtist, current item: BMusicVideo, sort: BMusicResultSort = .latest) async {
        guard item.id == artistVideos[artist.id]?.last?.id,
              artistVideoSorts[artist.id] == sort,
              artistVideoHasMore[artist.id] != false,
              loadingArtistID != artist.id,
              !loadingMoreArtistIDs.contains(artist.id)
        else {
            return
        }

        let nextPage = (artistVideoPages[artist.id] ?? 1) + 1
        loadingMoreArtistIDs.insert(artist.id)
        defer { loadingMoreArtistIDs.remove(artist.id) }

        do {
            let response = try await apiClient.spaceVideos(mid: artist.id, page: nextPage, pageSize: artistVideoPageSize, order: sort)
            let videos = BMusicVideo.spaceVideos(from: response, artist: artist)
            let existing = artistVideos[artist.id] ?? []
            let newVideos = videos.filter { video in
                !existing.contains { $0.id == video.id }
            }
            artistVideos[artist.id] = existing + newVideos
            artistVideoPages[artist.id] = nextPage
            artistVideoHasMore[artist.id] = videos.count == artistVideoPageSize
        } catch where error.isCancellation {
            return
        } catch {
            artistErrorMessages[artist.id] = error.localizedDescription
            Task { await refreshUser() }
        }
    }

    func isLoadingMoreArtistVideos(_ artist: BMusicArtist) -> Bool {
        loadingMoreArtistIDs.contains(artist.id)
    }

    func playAllArtistVideos(_ artist: BMusicArtist) async {
        guard let videos = artistVideos[artist.id], let first = videos.first else {
            return
        }
        await play(first, in: videos)
    }

    func playAllArtistVideos(_ videos: [BMusicVideo]) async {
        guard let first = videos.first else {
            return
        }
        await play(first, in: videos)
    }

    func showPlaylistPicker(for item: BMusicVideo) {
        playlistPickerItem = item
        playlistPickerItems = [item]
        showPlaylistPicker = true
    }

    func preparePartsPlaylistPicker(_ items: [BMusicVideo]) {
        playlistPickerItems = items
        playlistPickerItem = items.first
    }

    func addPickerItems(toPlaylist playlistID: UUID?) {
        let items = Self.deduplicatedVideos(playlistPickerItems)
        let ids = Set(items.map(\.id))
        if let playlistID, let index = playlists.firstIndex(where: { $0.id == playlistID }) {
            playlists[index].items.removeAll { ids.contains($0.id) }
            playlists[index].items.insert(contentsOf: items, at: 0)
        } else if playlistID == nil {
            let additions = items.filter { !isFavorite($0) }
            favorites.insert(contentsOf: additions, at: 0)
        }
        saveLibrary()
        if (playlistID == nil && cachesFavorites) || playlistID.map({ cachedPlaylistIDs.contains($0) }) == true {
            warmConfiguredAudioCache()
        }
    }

    func selectVideo(_ item: BMusicVideo, in context: [BMusicVideo]? = nil, isSearchResult: Bool = false, playNext: Bool = false) async {
        let requestID = UUID()
        videoSelectionRequestID = requestID
        var selected = item
        if item.partNumber == nil {
            do {
                let parts = try await fetchVideoParts(for: item)
                guard videoSelectionRequestID == requestID else { return }
                if parts.count > 1 {
                    selectedVideoParts = parts
                    selectsPartForNextPlayback = playNext
                    showVideoParts = true
                    return
                }
                selected = videoDetailsCache[item.bvid] ?? item
            } catch {
                guard videoSelectionRequestID == requestID else { return }
                if await BMusicAudioCache.shared.cachedURL(for: item.id) == nil {
                    errorMessage = error.localizedDescription
                    return
                }
            }
        }
        guard videoSelectionRequestID == requestID else { return }
        if playNext {
            playNextInQueue(selected)
        } else if isSearchResult {
            await playSearchResult(selected)
        } else if let context {
            await play(selected, in: context)
        } else {
            await play(selected)
        }
    }

    func playSelectedPart(_ item: BMusicVideo) async {
        let parts = selectedVideoParts
        if selectsPartForNextPlayback {
            playNextInQueue(item)
        } else {
            await play(item, in: parts)
        }
    }

    func playlist(id: UUID) -> BMusicPlaylist? {
        playlists.first { $0.id == id }
    }

    func createPlaylist(named name: String, adding item: BMusicVideo? = nil) {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanedName.isEmpty ? "新播放列表" : cleanedName
        var playlist = BMusicPlaylist(name: finalName)
        if let item {
            playlist.items.append(item)
        }
        playlists.insert(playlist, at: 0)
        saveLibrary()
    }

    func deletePlaylists(at offsets: IndexSet) {
        let removedIDs = offsets.compactMap { playlists.indices.contains($0) ? playlists[$0].id : nil }
        playlists.remove(atOffsets: offsets)
        cachedPlaylistIDs.subtract(removedIDs)
        saveCachePreferences()
        saveLibrary()
        pruneAudioCache()
    }

    func renamePlaylist(_ playlistID: UUID, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else {
            return
        }
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else {
            return
        }
        playlists[index].name = cleanedName
        saveLibrary()
    }

    func clearPlaylist(_ playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else {
            return
        }
        playlists[index].items = []
        saveLibrary()
        pruneAudioCache()
    }

    func add(_ item: BMusicVideo, toPlaylist playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else {
            return
        }
        playlists[index].items.removeAll { $0.id == item.id }
        playlists[index].items.insert(item, at: 0)
        saveLibrary()
        if cachedPlaylistIDs.contains(playlistID) {
            warmConfiguredAudioCache()
        }
    }

    func remove(_ item: BMusicVideo, fromPlaylist playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else {
            return
        }
        playlists[index].items.removeAll { $0.id == item.id }
        saveLibrary()
        pruneAudioCache()
    }

    func removeItems(fromPlaylist playlistID: UUID, at offsets: IndexSet) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else {
            return
        }
        playlists[index].items.remove(atOffsets: offsets)
        saveLibrary()
        pruneAudioCache()
    }

    func moveItems(inPlaylist playlistID: UUID, from source: IndexSet, to destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else {
            return
        }
        playlists[index].items.move(fromOffsets: source, toOffset: destination)
        saveLibrary()
    }

    func play(_ item: BMusicVideo, in queueContext: [BMusicVideo]) async {
        activeSearchQueueKeyword = nil
        let context = queueContext.contains(where: { $0.id == item.id }) ? queueContext : queueContext + [item]
        applyQueueContext(context, currentItem: item)
        await play(item)
    }

    func play(_ item: BMusicVideo) async {
        await startPlayback(item, automaticRetry: false)
    }

    private func startPlayback(_ item: BMusicVideo, automaticRetry: Bool) async {
        videoSelectionRequestID = UUID()
        if automaticRetry {
            let position = playbackProgress.position
            if position.isFinite {
                playbackRecoveryPosition = max(playbackRecoveryPosition, position)
            }
        } else {
            playbackRecoveryPosition = 0
            playbackRecoveryBudget.reset()
        }
        let startPosition = playbackRecoveryPosition
        let requestID = UUID()
        playbackRequestID = requestID
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = nil
        waitingForPlaybackNetwork = false
        nextAudioPrefetchTask?.cancel()
        nextAudioPrefetchTask = nil
        audioPrefetchGeneration = UUID()
        prefetchingAudioIDs.removeAll()
        if !automaticRetry {
            errorMessage = ""
            playbackFailureMessage = nil
        }

        if queueBaseline.isEmpty {
            queueBaseline = queue
        }
        if !queue.contains(where: { $0.id == item.id }) {
            queue.append(item)
        }
        if !queueBaseline.contains(where: { $0.id == item.id }) {
            queueBaseline.append(item)
        }
        currentQueueIndex = queue.firstIndex { $0.id == item.id }

        currentItem = item
        isResolvingPlayback = true
        playbackStateText = "加载中"
        let loadingDetail = automaticRetry ? "正在重新连接..." : "正在获取音频地址..."
        playbackDetail = loadingDetail
        playbackProgress.reset(detail: loadingDetail)
        playbackProgress.update(position: startPosition)
        defer {
            if isCurrentPlaybackRequest(requestID) {
                isResolvingPlayback = false
            }
        }

        do {
            if try await audioPlayer.playCached(
                cacheID: item.id,
                title: item.title,
                artist: item.author,
                artworkURL: item.coverURL?.absoluteString,
                startPosition: startPosition,
                legacyCacheID: item.partNumber == 1 ? item.bvid : nil
            ) {
                guard isCurrentPlaybackRequest(requestID) else {
                    return
                }
                currentItem = item
                playbackRecoveryPosition = 0
                addRecentlyPlayed(item)
                playbackDetail = "使用本地缓存播放"
                playbackProgress.update(position: startPosition, detail: "使用本地缓存播放")
                maybePrefetchNextAudio(position: playbackProgress.position, duration: playbackProgress.duration)
                return
            }

            let resolved = try await resolvePlayableVideo(item)
            guard isCurrentPlaybackRequest(requestID) else {
                return
            }

            currentItem = resolved.video
            replaceQueueItem(resolved.video)
            addRecentlyPlayed(resolved.video)
            _ = try await audioPlayer.play(
                url: resolved.audioURL,
                title: resolved.video.title,
                artist: resolved.video.author,
                artworkURL: resolved.video.coverURL?.absoluteString,
                cookie: cookieStore.read(),
                cacheID: resolved.video.id,
                startPosition: startPosition,
                duration: BMusicPlaybackDownloadPolicy.seconds(from: resolved.video.duration)
            )
            guard isCurrentPlaybackRequest(requestID) else {
                return
            }
            playbackRecoveryPosition = 0
        } catch where error.isCancellation {
            if isCurrentPlaybackRequest(requestID) {
                playbackStateText = "空闲"
                playbackDetail = currentItem == nil ? "未播放" : playbackDetail
            }
        } catch {
            guard isCurrentPlaybackRequest(requestID) else {
                return
            }
            isPlaying = false
            playbackStateText = "播放失败"
            audioPlayer.markPlaybackFailed()
            playbackDetail = error.localizedDescription
            playbackProgress.reset(detail: error.localizedDescription)
            playbackProgress.update(position: startPosition)
            errorMessage = error.localizedDescription
            playbackFailureMessage = errorMessage
            schedulePlaybackRecovery(for: item, requestID: requestID, limit: Self.playbackRetryLimit(for: error))
        }
    }

    func playNext() async {
        guard let next = nextQueueItem() else {
            return
        }
        await play(next)
    }

    func playPrevious() async {
        guard let previous = previousQueueItem() else {
            return
        }
        await play(previous)
    }

    func togglePlayPause() {
        if isPlaying {
            cancelPlaybackRecovery()
            _ = audioPlayer.pause()
        } else {
            if currentItem != nil, playbackStateText == "播放失败" || waitingForPlaybackNetwork || playbackRecoveryTask != nil {
                cancelPlaybackRecovery()
                Task { await retryCurrentPlayback() }
            } else {
                _ = audioPlayer.resume()
            }
        }
    }

    func seek(to seconds: Double) {
        _ = audioPlayer.seek(seconds: seconds)
    }

    func retryCurrentPlayback() async {
        guard let currentItem else { return }
        cancelPlaybackRecovery()
        playbackRecoveryBudget.reset()
        errorMessage = ""
        playbackFailureMessage = nil
        await startPlayback(currentItem, automaticRetry: true)
    }

    private func cancelPendingPlayback() {
        playbackRequestID = UUID()
        isResolvingPlayback = false
        playbackRecoveryTask?.cancel()
        nextAudioPrefetchTask?.cancel()
        playbackRecoveryTask = nil
        waitingForPlaybackNetwork = false
        nextAudioPrefetchTask = nil
    }

    private func isCurrentPlaybackRequest(_ requestID: UUID) -> Bool {
        playbackRequestID == requestID
    }

    static func playbackRetryLimit(for error: Error) -> Int {
        if let api = error as? BiliApiError {
            if case .httpStatus(let status) = api { return status == 408 || (500...599).contains(status) ? 3 : 0 }
            return 0
        }
        return NativeAudioPlayer.automaticRetryLimit(for: error)
    }

    func setPlaybackNetworkAvailable(_ available: Bool) {
        playbackNetworkAvailable = available
        if !available, playbackRecoveryTask != nil {
            playbackRecoveryTask?.cancel()
            playbackRecoveryTask = nil
            waitingForPlaybackNetwork = true
            playbackDetail = "网络不可用，等待网络恢复。"
        } else if available, waitingForPlaybackNetwork, let currentItem {
            waitingForPlaybackNetwork = false
            schedulePlaybackRecovery(for: currentItem, requestID: playbackRequestID, limit: playbackRecoveryLimit)
        }
    }

    private func schedulePlaybackRecovery(for item: BMusicVideo, requestID: UUID, limit: Int) {
        guard isCurrentPlaybackRequest(requestID) else {
            return
        }

        guard limit > 0 else {
            cancelPlaybackRecovery()
            playbackDetail += " 自动重试已停止，可点击播放重试。"
            return
        }
        guard playbackRecoveryTask == nil, !waitingForPlaybackNetwork else { return }
        playbackRecoveryLimit = limit
        playbackRecoveryBudget.failed()
        guard let delay = playbackRecoveryBudget.delay(limit: limit) else {
            playbackDetail = "已达到自动重试上限，请点击播放重试。"
            return
        }
        guard playbackNetworkAvailable != false else {
            waitingForPlaybackNetwork = true
            playbackDetail = "网络不可用，等待网络恢复。"
            return
        }
        playbackDetail = "播放中断，\(Int(delay)) 秒后自动重试（\(playbackRecoveryBudget.attempts + 1)/\(limit)）..."
        playbackRecoveryTask = Task { [weak self, requestID, item] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }

            await self?.retryPlaybackIfStillCurrent(item, requestID: requestID)
        }
    }

    private func retryPlaybackIfStillCurrent(_ item: BMusicVideo, requestID: UUID) async {
        guard !Task.isCancelled, isCurrentPlaybackRequest(requestID),
              currentItem?.id == item.id, playbackNetworkAvailable != false
        else {
            return
        }
        playbackRecoveryTask = nil
        playbackRecoveryBudget.consumeAttempt()
        await startPlayback(item, automaticRetry: true)
    }

    private func cancelPlaybackRecovery() {
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = nil
        waitingForPlaybackNetwork = false
    }

    private func maybePrefetchNextAudio(position: Double, duration: Double) {
        guard duration.isFinite,
              duration > 0,
              position >= duration * 0.5,
              playbackMode != .repeatOne,
              let currentItem,
              let next = nextQueueItem(),
              next.id != currentItem.id,
              !prefetchedAudioIDs.contains(next.id),
              !prefetchingAudioIDs.contains(next.id)
        else {
            return
        }

        prefetchingAudioIDs.insert(next.id)
        let generation = audioPrefetchGeneration
        nextAudioPrefetchTask = Task { [weak self, next] in
            guard let self else { return }
            defer {
                Task { @MainActor [weak self] in
                    guard let self, self.audioPrefetchGeneration == generation else { return }
                    self.prefetchingAudioIDs.remove(next.id)
                    self.nextAudioPrefetchTask = nil
                }
            }

            if await BMusicAudioCache.shared.cachedURL(for: next.id) != nil {
                await MainActor.run {
                    guard !Task.isCancelled, self.audioPrefetchGeneration == generation else { return }
                    _ = self.prefetchedAudioIDs.insert(next.id)
                }
                return
            }

            do {
                try await self.cacheAudio(next)
                await MainActor.run {
                    guard !Task.isCancelled, self.audioPrefetchGeneration == generation else { return }
                    _ = self.prefetchedAudioIDs.insert(next.id)
                    self.refreshAudioCacheSize()
                }
            } catch {
                return
            }
        }
    }

    func cyclePlaybackMode() {
        playbackMode = playbackMode.next
        rebuildQueueForPlaybackMode()
    }

    func startLogin() async {
        loginTask?.cancel()
        isPreparingLogin = true
        loginQRImage = nil
        loginMessage = "正在生成二维码..."
        defer { isPreparingLogin = false }

        do {
            let response = try await loginClient.generateQR()
            guard let dict = response as? [String: Any],
                  let oauthKey = dict["oauthKey"] as? String,
                  let qrImage = (dict["qrImage"] as? String)?.qrUIImage()
            else {
                throw BiliLoginError.invalidResponse
            }

            loginQRImage = qrImage
            loginMessage = "请使用哔哩哔哩客户端扫码确认。"
            pollLogin(oauthKey: oauthKey)
        } catch where error.isCancellation {
            loginMessage = "登录已取消。"
        } catch {
            loginMessage = error.localizedDescription
        }
    }

    func startWebLogin() {
        loginTask?.cancel()
        showLogin = false
        webLoginMessage = "请在页面中完成 B 站登录，成功后会自动返回。"
        guard !showWebLogin else {
            return
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            self.showWebLogin = true
        }
    }

    func handleWebLoginCookie(_ cookie: String) {
        guard !isCompletingWebLogin,
              cookie != lastWebLoginCookie,
              cookie.contains("SESSDATA") || cookie.contains("DedeUserID")
        else {
            return
        }

        lastWebLoginCookie = cookie
        Task {
            await completeWebLogin(cookie)
        }
    }

    func completeWebLogin(_ cookie: String) async {
        isCompletingWebLogin = true
        webLoginMessage = "正在验证网页登录状态..."
        defer { isCompletingWebLogin = false }

        do {
            let response = try await loginClient.acceptWebLoginCookie(cookie)
            let info = (response as? [String: Any])?["info"] as? [String: Any]
            isLoggedIn = info?["isLogin"] as? Bool ?? true
            hasVerifiedLoginStatus = true
            loginValidationID = UUID()
            loginNotice = nil
            userDisplayName = info?["uname"] as? String ?? "已登录"
            loginMessage = "网页登录成功。"
            webLoginMessage = "已登录：\(userDisplayName)"
            showWebLogin = false
            showLogin = false
        } catch {
            webLoginMessage = "还没有拿到有效登录状态，请继续完成网页验证。"
        }
    }

    func logout() async {
        loginValidationID = UUID()
        loginTask?.cancel()
        try? cookieStore.clear()
        clearWebLoginCookies()
        isLoggedIn = false
        hasVerifiedLoginStatus = true
        loginNotice = "尚未登录 B 站，部分在线功能可能受限。"
        userDisplayName = "未登录"
        loginQRImage = nil
        loginMessage = "已退出登录。"
        webLoginMessage = "已退出登录。"
        lastWebLoginCookie = ""
    }

    private func clearWebLoginCookies() {
        let cookieStore = WKWebsiteDataStore.default().httpCookieStore
        cookieStore.getAllCookies { cookies in
            for cookie in cookies where cookie.domain.contains("bilibili.com") || cookie.domain.contains("biliapi.net") {
                cookieStore.delete(cookie)
            }
        }
    }

    private func pollLogin(oauthKey: String) {
        loginTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                do {
                    let response = try await self.loginClient.pollQR(oauthKey: oauthKey)
                    guard let dict = response as? [String: Any] else {
                        continue
                    }
                    self.loginMessage = dict["message"] as? String ?? self.loginMessage
                    if dict["status"] as? String == "confirmed" {
                        await self.refreshUser()
                        self.showLogin = false
                        self.loginTask?.cancel()
                        return
                    }
                    if dict["status"] as? String == "failed" {
                        self.loginTask?.cancel()
                        return
                    }
                } catch where error.isCancellation {
                    return
                } catch {
                    self.loginMessage = error.localizedDescription
                }
            }
        }
    }

    private func replaceQueueItem(_ item: BMusicVideo) {
        if let currentQueueIndex, queue.indices.contains(currentQueueIndex) {
            queue[currentQueueIndex] = item
        } else if let index = queue.firstIndex(where: { $0.id == item.id }) {
            queue[index] = item
            currentQueueIndex = index
        } else {
            return
        }

        if let baselineIndex = queueBaseline.firstIndex(where: { $0.id == item.id }) {
            queueBaseline[baselineIndex] = item
        }

        if let favoriteIndex = favorites.firstIndex(where: { $0.id == item.id }) {
            favorites[favoriteIndex] = item
        }
        if let recentIndex = recentlyPlayed.firstIndex(where: { $0.id == item.id }) {
            recentlyPlayed[recentIndex] = item
        }
        for playlistIndex in playlists.indices {
            if let itemIndex = playlists[playlistIndex].items.firstIndex(where: { $0.id == item.id }) {
                playlists[playlistIndex].items[itemIndex] = item
            }
        }
        saveLibrary()
    }

    private func addRecentlyPlayed(_ item: BMusicVideo) {
        recentlyPlayed.removeAll { $0.id == item.id }
        recentlyPlayed.insert(item, at: 0)
        if recentlyPlayed.count > 100 {
            recentlyPlayed = Array(recentlyPlayed.prefix(100))
        }
        saveLibrary()
        pruneAudioCache()
    }

    private func cacheAudio(_ item: BMusicVideo) async throws {
        if await BMusicAudioCache.shared.cachedURL(for: item.id, legacyID: item.partNumber == 1 ? item.bvid : nil) != nil {
            return
        }
        let resolved = try await resolvePlayableVideo(item)
        guard let audioURL = URL(string: resolved.audioURL) else {
            throw NativeAudioError.invalidURL
        }
        _ = try await BMusicAudioCache.shared.audioURL(
            for: resolved.video.id,
            sourceURL: audioURL,
            cookie: cookieStore.read(),
            duration: BMusicPlaybackDownloadPolicy.seconds(from: resolved.video.duration)
        )
    }

    private func configuredAudioCacheItems() -> [BMusicVideo] {
        var items: [BMusicVideo] = []
        if cachesFavorites {
            items.append(contentsOf: favorites)
        }
        for playlist in playlists where cachedPlaylistIDs.contains(playlist.id) {
            items.append(contentsOf: playlist.items)
        }
        return Self.deduplicatedVideos(items)
    }

    private func configuredAudioCacheIDs() -> Set<String> {
        Set(configuredAudioCacheItems().map(\.id))
    }

    private func audioCacheKeepIDs() -> Set<String> {
        var ids = Set<String>()
        if cachesRecentPlays {
            ids.formUnion(recentlyPlayed.prefix(100).map(\.id))
        }
        ids.formUnion(configuredAudioCacheIDs())
        if let currentItem {
            ids.insert(currentItem.id)
        }
        return ids
    }

    private func restoreLibrary() {
        let snapshot = libraryStore.load()
        queue = snapshot.queue
        queueBaseline = snapshot.queueBaseline.isEmpty ? snapshot.queue : snapshot.queueBaseline
        favorites = snapshot.favorites
        recentlyPlayed = snapshot.recentlyPlayed
        playlists = snapshot.playlists
        favoriteArtists = snapshot.favoriteArtists
    }

    private func restoreCachePreferences() {
        let preferences = cachePreferencesStore.load()
        cachesRecentPlays = preferences.cachesRecentPlays
        cachesFavorites = preferences.cachesFavorites
        cachedPlaylistIDs = Set(preferences.cachedPlaylistIDs)
    }

    private func restorePlaybackPreferences() {
        let preferences = playbackPreferencesStore.load()
        balancesVolume = preferences.balancesVolume
        equalizerPreset = preferences.equalizerPreset
        audioPlayer.setVolumeBalancingEnabled(preferences.balancesVolume)
        audioPlayer.setEqualizerPreset(preferences.equalizerPreset)
    }

    private func savePlaybackPreferences() {
        playbackPreferencesStore.save(BMusicPlaybackPreferences(
            balancesVolume: balancesVolume,
            equalizerPreset: equalizerPreset
        ))
    }

    private func saveLibrary() {
        libraryStore.save(BMusicLibrarySnapshot(
            queue: queue,
            queueBaseline: queueBaseline,
            favorites: favorites,
            recentlyPlayed: recentlyPlayed,
            playlists: playlists,
            favoriteArtists: favoriteArtists
        ))
    }

    private func saveCachePreferences() {
        cachePreferencesStore.save(BMusicCachePreferences(
            cachesRecentPlays: cachesRecentPlays,
            cachesFavorites: cachesFavorites,
            cachedPlaylistIDs: Array(cachedPlaylistIDs)
        ))
    }

    private func listBackups() -> [BMusicListBackup] {
        var backups: [BMusicListBackup] = []
        if !favorites.isEmpty {
            backups.append(BMusicListBackup(kind: .favorites, name: "我的收藏", items: favorites))
        }
        backups.append(contentsOf: playlists.map { playlist in
            BMusicListBackup(kind: .playlist, name: playlist.name, playlistID: playlist.id, items: playlist.items)
        })
        return backups
    }

    private func restoreListBackup(_ backup: BMusicListBackup, summary: inout BMusicListImportSummary) {
        let items = Self.deduplicatedVideos(backup.items)

        switch backup.kind {
        case .favorites:
            favorites = items
            summary.restoredFavorites = true
        case .playlist:
            if let playlistID = backup.playlistID,
               let index = playlists.firstIndex(where: { $0.id == playlistID }) {
                playlists[index].name = backup.name
                playlists[index].items = items
                summary.updatedPlaylists += 1
            } else if let index = playlists.firstIndex(where: { $0.name == backup.name }) {
                playlists[index].items = items
                summary.updatedPlaylists += 1
            } else {
                playlists.insert(BMusicPlaylist(id: backup.playlistID ?? UUID(), name: backup.name, items: items), at: 0)
                summary.createdPlaylists += 1
            }
        }
    }

    private static func deduplicatedVideos(_ videos: [BMusicVideo]) -> [BMusicVideo] {
        var seen = Set<String>()
        return videos.filter { seen.insert($0.id).inserted }
    }

    private static func deduplicatedStrings(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { value in
            let normalized = value.lowercased()
            return seen.insert(normalized).inserted
        }
    }

    private static func deduplicatedRecommendations(_ values: [BMusicRecommendation]) -> [BMusicRecommendation] {
        var seen = Set<String>()
        return values.filter { value in
            seen.insert(value.keyword.lowercased()).inserted
        }
    }

    private func nextQueueItem() -> BMusicVideo? {
        guard !queue.isEmpty else {
            return nil
        }

        guard let index = resolvedCurrentQueueIndex() else {
            return queue.first
        }

        if queue.indices.contains(index + 1) {
            return queue[index + 1]
        }

        return playbackMode == .repeatOne ? nil : queue.first
    }

    private func previousQueueItem() -> BMusicVideo? {
        guard !queue.isEmpty else {
            return nil
        }

        guard let index = resolvedCurrentQueueIndex() else {
            return queue.first
        }

        if queue.indices.contains(index - 1) {
            return queue[index - 1]
        }

        return playbackMode == .repeatOne ? nil : queue.last
    }

    private func resolvedCurrentQueueIndex() -> Int? {
        if let currentQueueIndex, queue.indices.contains(currentQueueIndex) {
            return currentQueueIndex
        }

        guard let currentItem,
              let index = queue.firstIndex(where: { $0.id == currentItem.id })
        else {
            return nil
        }

        currentQueueIndex = index
        return index
    }

    private func currentQueueDisplayIndex() -> Int? {
        if let currentQueueIndex, queue.indices.contains(currentQueueIndex) {
            return currentQueueIndex
        }

        guard let currentItem else {
            return nil
        }

        return queue.firstIndex { $0.id == currentItem.id }
    }

    private func syncCurrentQueueIndex() {
        currentQueueIndex = currentItem.flatMap { current in
            queue.firstIndex { $0.id == current.id }
        }
    }

    private func applyQueueContext(_ context: [BMusicVideo], currentItem: BMusicVideo) {
        let normalized = Self.deduplicatedVideos(context)
        guard !normalized.isEmpty else {
            return
        }

        queueBaseline = normalized
        if playbackMode == .shuffle {
            queue = shuffledQueue(from: normalized, currentItem: currentItem)
        } else {
            queue = normalized
        }
        currentQueueIndex = queue.firstIndex { $0.id == currentItem.id }
        saveLibrary()
    }

    func appendLoadedSearchResultsToActiveQueue(_ items: [BMusicVideo]) {
        guard !items.isEmpty,
              activeSearchQueueKeyword == normalizedSearchKeyword()
        else {
            return
        }

        if let currentItem {
            if playbackMode == .shuffle {
                let known = Set(queue.map(\.id)).union(queueBaseline.map(\.id))
                let newItems = Self.deduplicatedVideos(items).filter { !known.contains($0.id) }
                queueBaseline.append(contentsOf: newItems)
                queue.append(contentsOf: newItems.shuffled())
                syncCurrentQueueIndex()
                saveLibrary()
            } else {
                applyQueueContext(results, currentItem: currentItem)
            }
        }
    }

    private func sortedSearchResults(_ items: [BMusicVideo]) -> [BMusicVideo] {
        switch searchSort {
        case .default:
            return items
        case .latest:
            return items.stablySorted { lhs, rhs in
                (lhs.publishedAt ?? 0) > (rhs.publishedAt ?? 0)
            }
        case .mostPlayed:
            return items.stablySorted { lhs, rhs in
                (lhs.playCount ?? 0) > (rhs.playCount ?? 0)
            }
        }
    }

    private func normalizedSearchKeyword() -> String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func rebuildQueueForPlaybackMode() {
        let baseline = queueBaseline.isEmpty ? queue : queueBaseline
        guard !baseline.isEmpty else {
            return
        }

        if playbackMode == .shuffle {
            queue = shuffledQueue(from: baseline, currentItem: currentItem)
        } else {
            queue = baseline
        }
        syncCurrentQueueIndex()
        saveLibrary()
    }

    private func shuffledQueue(from items: [BMusicVideo], currentItem: BMusicVideo?) -> [BMusicVideo] {
        let normalized = Self.deduplicatedVideos(items)
        guard !normalized.isEmpty else {
            return []
        }

        guard let currentItem else {
            return normalized.shuffled()
        }

        let current = normalized.first(where: { $0.id == currentItem.id }) ?? currentItem
        let remaining = normalized.filter { $0.id != current.id }.shuffled()
        return [current] + remaining
    }

    private func handlePlaybackEnded() {
        switch playbackMode {
        case .repeatOne:
            _ = audioPlayer.seek(seconds: 0)
            _ = audioPlayer.resume()
        case .listLoop, .shuffle:
            Task { await playNext() }
        }
    }

    private func resolvePlayableVideo(_ item: BMusicVideo) async throws -> (video: BMusicVideo, audioURL: String) {
        var video = item
        var cid = item.cid

        if cid == nil {
            if let detail = videoDetailsCache[item.bvid] {
                video = detail
                cid = detail.cid
            } else {
                let response = try await apiClient.request(payload: [
                    "contentScriptQuery": "getVideoInfo",
                    "bvid": item.bvid
                ])
                if let detail = BMusicVideo.detail(from: response, fallback: item) {
                    video = detail
                    cid = detail.cid
                    videoDetailsCache[item.bvid] = detail
                    videoPartsCache[item.bvid] = BMusicVideo.parts(from: response, fallback: detail)
                }
            }
        }

        guard let cid else {
            throw BMusicError.missingCID
        }

        let playURL = try await apiClient.request(payload: [
            "contentScriptQuery": "getAudioOfVideo",
            "bvid": video.bvid,
            "cid": cid,
            "fnval": 16
        ])

        guard let audioURL = BMusicVideo.bestAudioURL(from: playURL) else {
            throw BMusicError.missingAudioURL
        }

        return (video, audioURL)
    }

    private func openDirectVideo(bvid: String) async throws {
        let fallback = BMusicVideo.placeholder(bvid: bvid)
        let response = try await apiClient.request(payload: [
            "contentScriptQuery": "getVideoInfo",
            "bvid": bvid
        ])
        guard let video = BMusicVideo.detail(from: response, fallback: fallback),
              video.cid != nil
        else {
            throw BMusicError.invalidVideo
        }

        results = [video]
        loadedSearchResults = [video]
        hasMore = false
        page = 1
        activeSearchQueueKeyword = nil
        let parts = BMusicVideo.parts(from: response, fallback: video)
        videoPartsCache[bvid] = parts
        videoDetailsCache[bvid] = video
        if parts.count > 1 {
            selectedVideoParts = parts
            selectsPartForNextPlayback = false
            showVideoParts = true
            return
        }
        applyQueueContext([video], currentItem: video)
        await play(video)
    }

    func handleAudioEvent(_ event: String, payload: [String: Any]) {
        switch event {
        case "native-audio-state":
            let state = payload["state"] as? String ?? ""
            playbackStateText = BMusicPlaybackState.label(for: state)
            isPlaying = state == "playing"
            let message = payload["message"] as? String ?? ""
            playbackDetail = message.isEmpty ? playbackStateText : message
            playbackProgress.update(
                position: payload["position"] as? Double,
                duration: payload["duration"] as? Double,
                detail: message.isEmpty ? nil : message
            )
            if state == "ended" {
                cancelPlaybackRecovery()
                handlePlaybackEnded()
            } else if state == "buffering", let currentItem {
                schedulePlaybackRecovery(for: currentItem, requestID: playbackRequestID, limit: 3)
            } else if state == "failed", let currentItem {
                errorMessage = message
                playbackFailureMessage = message
                schedulePlaybackRecovery(for: currentItem, requestID: playbackRequestID, limit: payload["retryLimit"] as? Int ?? 0)
            } else if state == "playing" || state == "ready" || state == "paused" || state == "stopped" {
                cancelPlaybackRecovery()
                if state == "playing", errorMessage == playbackFailureMessage {
                    errorMessage = ""
                    playbackFailureMessage = nil
                }
            }
        case "native-audio-progress":
            let position = payload["position"] as? Double ?? 0
            let duration = payload["duration"] as? Double ?? 0
            if let nextIsPlaying = payload["isPlaying"] as? Bool, nextIsPlaying != isPlaying {
                isPlaying = nextIsPlaying
            }
            playbackProgress.update(position: position, duration: duration)
            if isPlaying {
                cancelPlaybackRecovery()
                playbackRecoveryBudget.recordProgress(position: position, time: ProcessInfo.processInfo.systemUptime)
            }
            maybePrefetchNextAudio(position: position, duration: duration)
        case "native-audio-command":
            if payload["command"] as? String == "retry" {
                Task { await retryCurrentPlayback() }
            } else if payload["command"] as? String == "next" {
                Task { await playNext() }
            } else if payload["command"] as? String == "previous" {
                Task { await playPrevious() }
            }
        default:
            break
        }
    }
}

struct BMusicVideo: Codable, Identifiable, Hashable {
    var id: String
    let bvid: String
    var cid: Int?
    var title: String
    var author: String
    var authorID: Int?
    var cover: String
    var duration: String
    var playCount: Int?
    var publishedAt: Int?
    var partNumber: Int?
    var videoTitle: String?

    private init(
        id: String,
        bvid: String,
        cid: Int?,
        title: String,
        author: String,
        authorID: Int?,
        cover: String,
        duration: String,
        playCount: Int? = nil,
        publishedAt: Int? = nil
    ) {
        self.id = id
        self.bvid = bvid
        self.cid = cid
        self.title = title
        self.author = author
        self.authorID = authorID
        self.cover = cover
        self.duration = duration
        self.playCount = playCount
        self.publishedAt = publishedAt
    }

    var coverURL: URL? {
        let normalized: String
        if cover.hasPrefix("//") {
            normalized = "https:\(cover)"
        } else if cover.hasPrefix("http://") {
            normalized = "https://\(cover.dropFirst("http://".count))"
        } else {
            normalized = cover
        }
        return URL(string: normalized)
    }

    var subtitle: String {
        [author, duration].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var artist: BMusicArtist? {
        guard let authorID, !author.isEmpty else {
            return nil
        }
        return BMusicArtist(id: authorID, name: author)
    }

    static func placeholder(bvid: String) -> BMusicVideo {
        BMusicVideo(
            id: bvid,
            bvid: bvid,
            cid: nil,
            title: bvid,
            author: "",
            authorID: nil,
            cover: "",
            duration: "",
            playCount: nil,
            publishedAt: nil
        )
    }

    static func videos(from response: Any) -> [BMusicVideo] {
        let root = response as? [String: Any]
        let data = root?["data"] as? [String: Any]
        let result = data?["result"] as? [[String: Any]] ?? []
        return result.compactMap { BMusicVideo(searchResult: $0) }
    }

    static func detail(from response: Any, fallback: BMusicVideo) -> BMusicVideo? {
        guard let root = response as? [String: Any],
              let data = root["data"] as? [String: Any]
        else {
            return nil
        }

        var video = fallback
        if fallback.partNumber == nil {
            video.cid = data.intValue(for: "cid")
            video.title = (data["title"] as? String)?.cleanedHTML() ?? fallback.title
        }
        video.cover = data["pic"] as? String ?? fallback.cover
        if let owner = data["owner"] as? [String: Any],
           let name = owner["name"] as? String,
           !name.isEmpty {
            video.author = name
            video.authorID = owner.intValue(for: "mid") ?? fallback.authorID
        }
        if fallback.partNumber == nil, let duration = data.intValue(for: "duration") {
            video.duration = Double(duration).durationText
        }
        return video
    }

    static func parts(from response: Any, fallback: BMusicVideo) -> [BMusicVideo] {
        var parent = fallback
        parent.partNumber = nil
        parent.videoTitle = nil
        guard let root = response as? [String: Any],
              let data = root["data"] as? [String: Any],
              let pages = data["pages"] as? [[String: Any]],
              let detail = detail(from: response, fallback: parent)
        else { return [] }
        return pages.enumerated().compactMap { index, page in
            guard let cid = page.intValue(for: "cid"), cid > 0 else { return nil }
            var part = detail
            part.id = "\(detail.bvid)_\(cid)"
            part.cid = cid
            part.partNumber = page.intValue(for: "page") ?? index + 1
            part.videoTitle = detail.title
            let title = (page["part"] as? String ?? "").cleanedHTML()
            part.title = title.isEmpty ? "P\(part.partNumber ?? index + 1) · \(detail.title)" : title
            if let duration = page.intValue(for: "duration") {
                part.duration = Double(duration).durationText
            }
            return part
        }
    }

    static func bestAudioURL(from response: Any) -> String? {
        guard let root = response as? [String: Any],
              let data = root["data"] as? [String: Any]
        else {
            return nil
        }

        if let dash = data["dash"] as? [String: Any],
           let audio = dash["audio"] as? [[String: Any]] {
            let sorted = audio.sorted {
                ($0.intValue(for: "bandwidth") ?? 0) > ($1.intValue(for: "bandwidth") ?? 0)
            }
            for item in sorted {
                if let url = item["baseUrl"] as? String ?? item["base_url"] as? String {
                    return url
                }
                if let backup = item["backupUrl"] as? [String], let url = backup.first {
                    return url
                }
                if let backup = item["backup_url"] as? [String], let url = backup.first {
                    return url
                }
            }
        }

        if let durl = data["durl"] as? [[String: Any]] {
            return durl.compactMap { $0["url"] as? String }.first
        }

        return nil
    }

    static func spaceVideos(from response: Any, artist: BMusicArtist) -> [BMusicVideo] {
        guard let root = response as? [String: Any],
              let data = root["data"] as? [String: Any],
              let list = data["list"] as? [String: Any],
              let vlist = list["vlist"] as? [[String: Any]]
        else {
            return []
        }

        return vlist.compactMap { BMusicVideo(spaceVideo: $0, artist: artist) }
    }

    static func musicToplistVideos(from response: Any) -> [BMusicVideo] {
        guard let root = response as? [String: Any],
              let data = root["data"] as? [String: Any],
              let list = data["list"] as? [[String: Any]]
        else {
            return []
        }

        return list.compactMap { BMusicVideo(musicToplistItem: $0) }
    }

    private init?(searchResult: [String: Any]) {
        guard let bvid = searchResult["bvid"] as? String, !bvid.isEmpty else {
            return nil
        }
        self.id = bvid
        self.bvid = bvid
        self.cid = searchResult.intValue(for: "cid")
        self.title = (searchResult["title"] as? String ?? "未命名视频").cleanedHTML()
        self.author = searchResult["author"] as? String ?? searchResult["typename"] as? String ?? ""
        self.authorID = searchResult.intValue(for: "mid") ?? searchResult.intValue(for: "upic_mid")
        self.cover = searchResult["pic"] as? String ?? ""
        self.playCount = searchResult.intValue(for: "play")
            ?? searchResult.intValue(for: "click")
            ?? searchResult.intValue(for: "view")
        self.publishedAt = searchResult.intValue(for: "pubdate")
            ?? searchResult.intValue(for: "senddate")
            ?? searchResult.intValue(for: "created")

        if let duration = searchResult["duration"] as? String {
            self.duration = duration
        } else if let duration = searchResult.intValue(for: "duration") {
            self.duration = Double(duration).durationText
        } else {
            self.duration = ""
        }
    }

    private init?(spaceVideo: [String: Any], artist: BMusicArtist) {
        guard let bvid = spaceVideo["bvid"] as? String, !bvid.isEmpty else {
            return nil
        }
        self.id = bvid
        self.bvid = bvid
        self.cid = spaceVideo.intValue(for: "cid")
        self.title = (spaceVideo["title"] as? String ?? "未命名视频").cleanedHTML()
        self.author = artist.name
        self.authorID = artist.id
        self.cover = spaceVideo["pic"] as? String ?? ""
        self.playCount = spaceVideo.intValue(for: "play")
            ?? spaceVideo.intValue(for: "click")
            ?? spaceVideo.intValue(for: "view")
        self.publishedAt = spaceVideo.intValue(for: "created")
            ?? spaceVideo.intValue(for: "pubdate")
            ?? spaceVideo.intValue(for: "senddate")

        if let duration = spaceVideo["length"] as? String {
            self.duration = duration
        } else if let duration = spaceVideo.intValue(for: "duration") {
            self.duration = Double(duration).durationText
        } else {
            self.duration = ""
        }
    }

    private init?(musicToplistItem: [String: Any]) {
        let bvid = (musicToplistItem["creation_bvid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (musicToplistItem["mv_bvid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard let bvid else {
            return nil
        }

        let musicTitle = (musicToplistItem["music_title"] as? String ?? "未命名歌曲").cleanedHTML()
        let singer = (musicToplistItem["singer"] as? String ?? "").cleanedHTML()
        let displayTitle: String
        if !singer.isEmpty {
            displayTitle = "\(musicTitle) - \(singer)"
        } else {
            displayTitle = musicTitle
        }

        self.id = bvid
        self.bvid = bvid
        self.cid = musicToplistItem.intValue(for: "creation_first_cid")
        self.title = displayTitle
        self.author = musicToplistItem["creation_nickname"] as? String ?? singer
        self.authorID = musicToplistItem.intValue(for: "creation_up")
        self.cover = musicToplistItem["mv_cover"] as? String
            ?? musicToplistItem["creation_cover"] as? String
            ?? ""
        self.playCount = musicToplistItem.intValue(for: "creation_play")
            ?? musicToplistItem.intValue(for: "play")
            ?? musicToplistItem.intValue(for: "view")
        self.publishedAt = musicToplistItem.intValue(for: "creation_pubdate")
            ?? musicToplistItem.intValue(for: "pubdate")
            ?? musicToplistItem.intValue(for: "created")

        if let duration = musicToplistItem.intValue(for: "creation_duration") {
            self.duration = Double(duration).durationText
        } else {
            self.duration = ""
        }
    }
}

struct BMusicMusicToplistPeriod {
    let listID: Int
    let period: Int
    let publishDate: Date

    var displayText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日更新"
        return "第 \(period) 期 · \(formatter.string(from: publishDate))"
    }

    static func latest(from response: Any) -> BMusicMusicToplistPeriod? {
        guard let root = response as? [String: Any],
              let data = root["data"] as? [String: Any],
              let list = data["list"] as? [String: [[String: Any]]]
        else {
            return nil
        }

        let now = Date().timeIntervalSince1970
        let periods = list.values.flatMap { $0 }.compactMap { item -> BMusicMusicToplistPeriod? in
            guard let listID = item.intValue(for: "ID") else {
                return nil
            }
            let period = item.intValue(for: "priod") ?? item.intValue(for: "period") ?? 0
            let publishTime = item.intValue(for: "publish_time") ?? 0
            return BMusicMusicToplistPeriod(
                listID: listID,
                period: period,
                publishDate: Date(timeIntervalSince1970: TimeInterval(publishTime))
            )
        }

        return periods
            .filter { $0.publishDate.timeIntervalSince1970 <= now + 24 * 60 * 60 }
            .max { $0.publishDate < $1.publishDate }
            ?? periods.max { $0.publishDate < $1.publishDate }
    }
}

private extension Array {
    func stablySorted(_ areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
        enumerated()
            .sorted { lhs, rhs in
                if areInIncreasingOrder(lhs.element, rhs.element) {
                    return true
                }
                if areInIncreasingOrder(rhs.element, lhs.element) {
                    return false
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

struct BMusicArtist: Codable, Identifiable, Hashable {
    let id: Int
    var name: String
}

struct BMusicPlaylist: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var items: [BMusicVideo]

    init(id: UUID = UUID(), name: String, items: [BMusicVideo] = []) {
        self.id = id
        self.name = name
        self.items = items
    }
}

enum BMusicError: LocalizedError {
    case invalidVideo
    case missingCID
    case missingAudioURL

    var errorDescription: String? {
        switch self {
        case .invalidVideo:
            return "没有找到这个 BV 号对应的视频。"
        case .missingCID:
            return "没有拿到视频 CID，无法解析音频。"
        case .missingAudioURL:
            return "没有找到可播放的音频地址。"
        }
    }
}

enum BMusicPlaybackState {
    static func label(for state: String) -> String {
        switch state {
        case "loading":
            return "加载中"
        case "ready":
            return "准备就绪"
        case "playing":
            return "播放中"
        case "paused":
            return "已暂停"
        case "buffering":
            return "缓冲中"
        case "ended":
            return "已结束"
        case "failed":
            return "播放失败"
        case "stopped":
            return "已停止"
        default:
            return state.isEmpty ? "空闲" : state
        }
    }
}

enum BMusicPlaybackMode: String, CaseIterable {
    case listLoop
    case repeatOne
    case shuffle

    var title: String {
        switch self {
        case .listLoop:
            return "列表循环"
        case .repeatOne:
            return "单曲循环"
        case .shuffle:
            return "随机播放"
        }
    }

    var systemImage: String {
        switch self {
        case .listLoop:
            return "repeat"
        case .repeatOne:
            return "repeat.1"
        case .shuffle:
            return "shuffle"
        }
    }

    var next: BMusicPlaybackMode {
        let modes = Self.allCases
        guard let index = modes.firstIndex(of: self) else {
            return .listLoop
        }
        return modes[modes.index(after: index) == modes.endIndex ? modes.startIndex : modes.index(after: index)]
    }
}

struct BMusicLibrarySnapshot: Codable {
    var queue: [BMusicVideo] = []
    var queueBaseline: [BMusicVideo] = []
    var favorites: [BMusicVideo] = []
    var recentlyPlayed: [BMusicVideo] = []
    var playlists: [BMusicPlaylist] = []
    var favoriteArtists: [BMusicArtist] = []

    enum CodingKeys: String, CodingKey {
        case queue
        case queueBaseline
        case favorites
        case recentlyPlayed
        case playlists
        case favoriteArtists
    }

    init(
        queue: [BMusicVideo] = [],
        queueBaseline: [BMusicVideo] = [],
        favorites: [BMusicVideo] = [],
        recentlyPlayed: [BMusicVideo] = [],
        playlists: [BMusicPlaylist] = [],
        favoriteArtists: [BMusicArtist] = []
    ) {
        self.queue = queue
        self.queueBaseline = queueBaseline
        self.favorites = favorites
        self.recentlyPlayed = recentlyPlayed
        self.playlists = playlists
        self.favoriteArtists = favoriteArtists
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        queue = try container.decodeIfPresent([BMusicVideo].self, forKey: .queue) ?? []
        queueBaseline = try container.decodeIfPresent([BMusicVideo].self, forKey: .queueBaseline) ?? queue
        favorites = try container.decodeIfPresent([BMusicVideo].self, forKey: .favorites) ?? []
        recentlyPlayed = try container.decodeIfPresent([BMusicVideo].self, forKey: .recentlyPlayed) ?? []
        playlists = try container.decodeIfPresent([BMusicPlaylist].self, forKey: .playlists) ?? []
        favoriteArtists = try container.decodeIfPresent([BMusicArtist].self, forKey: .favoriteArtists) ?? []
    }
}

struct BMusicListBackup: Codable {
    enum Kind: String, Codable {
        case favorites
        case playlist
    }

    var formatVersion = 1
    var appName = "B-Music"
    var exportedAt = Date()
    var kind: Kind
    var name: String
    var playlistID: UUID?
    var items: [BMusicVideo]
}

enum BMusicListBackupFiles {
    private static let prefix = "BMusicListBackups-"

    static func write(_ backups: [BMusicListBackup], baseDirectory: URL = FileManager.default.temporaryDirectory) throws -> [URL] {
        guard !backups.isEmpty else { return [] }
        let directory = baseDirectory.appendingPathComponent("\(prefix)\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            return try backups.enumerated().map { index, backup in
                let name = backup.name.safeBackupFilename
                let url = directory.appendingPathComponent("B-Music-\(index + 1)-\(name).json")
                try encoder.encode(backup).write(to: url, options: .atomic)
                return url
            }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    static func remove(_ urls: [URL], baseDirectory: URL = FileManager.default.temporaryDirectory) {
        for directory in Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL }) {
            guard directory.lastPathComponent.hasPrefix(prefix),
                  directory.deletingLastPathComponent().standardizedFileURL == baseDirectory.standardizedFileURL else { continue }
            try? FileManager.default.removeItem(at: directory)
        }
    }

    static func removeExpired(baseDirectory: URL = FileManager.default.temporaryDirectory, now: Date = Date()) {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let directories = (try? FileManager.default.contentsOfDirectory(at: baseDirectory,
            includingPropertiesForKeys: Array(keys))) ?? []
        for directory in directories where directory.lastPathComponent.hasPrefix(prefix) {
            guard let values = try? directory.resourceValues(forKeys: keys),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let modified = values.contentModificationDate, now.timeIntervalSince(modified) > 86400 else { continue }
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

struct BMusicListImportSummary {
    var importedFiles = 0
    var failedFiles = 0
    var restoredFavorites = false
    var updatedPlaylists = 0
    var createdPlaylists = 0
}

struct BMusicRecommendation: Codable, Identifiable, Hashable {
    var keyword: String
    var score: Int

    var id: String {
        keyword
    }
}

struct BMusicWeightedKeyword {
    var keyword: String
    var score: Int
}

struct BMusicRecommendationSnapshot: Codable {
    var updatedAt: Date
    var recommendations: [BMusicRecommendation]

    enum CodingKeys: String, CodingKey {
        case updatedAt
        case recommendations
        case keywords
    }

    init(updatedAt: Date, recommendations: [BMusicRecommendation]) {
        self.updatedAt = updatedAt
        self.recommendations = recommendations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        if let recommendations = try container.decodeIfPresent([BMusicRecommendation].self, forKey: .recommendations) {
            self.recommendations = recommendations
        } else {
            let keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
            self.recommendations = keywords.enumerated().map { index, keyword in
                BMusicRecommendation(keyword: keyword, score: max(1, 10 - index))
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(recommendations, forKey: .recommendations)
    }
}

final class BMusicRecommendationStore {
    static let displayLimit = 14
    static let fallbackKeywords = ["周杰伦", "邓紫棋", "林俊杰", "洛天依", "起风了", "晴天", "达拉崩吧", "光年之外"]
    static let fallbackRecommendations = fallbackKeywords.enumerated().map { index, keyword in
        BMusicRecommendation(keyword: keyword, score: max(1, 10 - index))
    }

    private let key = "b-music-recommendations-v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> BMusicRecommendationSnapshot? {
        guard let data = defaults.data(forKey: key) else {
            return nil
        }
        return try? JSONDecoder().decode(BMusicRecommendationSnapshot.self, from: data)
    }

    func save(_ snapshot: BMusicRecommendationSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else {
            return
        }
        defaults.set(data, forKey: key)
    }

    static func rotatedFallbackRecommendations() -> [BMusicRecommendation] {
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        let offset = day % fallbackRecommendations.count
        return Array(fallbackRecommendations[offset...]) + Array(fallbackRecommendations[..<offset])
    }

    static func displayRecommendations(from recommendations: [BMusicRecommendation], seed: Int) -> [BMusicRecommendation] {
        let source = recommendations.isEmpty ? fallbackRecommendations : recommendations
        return source
            .sorted { lhs, rhs in
                let lhsRank = lhs.score * 10 + stableJitter(lhs.keyword, seed: seed)
                let rhsRank = rhs.score * 10 + stableJitter(rhs.keyword, seed: seed)
                if lhsRank == rhsRank {
                    return lhs.keyword < rhs.keyword
                }
                return lhsRank > rhsRank
            }
            .prefix(displayLimit)
            .enumerated()
            .sorted { lhs, rhs in
                let left = stableJitter(lhs.element.keyword, seed: seed + lhs.offset + 11)
                let right = stableJitter(rhs.element.keyword, seed: seed + rhs.offset + 11)
                return left > right
            }
            .map(\.element)
    }

    private static func stableJitter(_ keyword: String, seed: Int) -> Int {
        abs((keyword + "\(seed)").stableHash % 100)
    }
}

enum BMusicRecommendationExtractor {
    static func keywords(fromRankingResponse response: Any) -> [BMusicWeightedKeyword] {
        guard let root = response as? [String: Any],
              let data = root["data"] as? [String: Any],
              let list = data["list"] as? [[String: Any]]
        else {
            return []
        }

        return list.enumerated().flatMap { index, item -> [BMusicWeightedKeyword] in
            let baseScore = max(1, 36 - index)
            var values: [BMusicWeightedKeyword] = []
            if let title = item["title"] as? String {
                values.append(contentsOf: weightedKeywords(fromTitle: title).map { keyword in
                    BMusicWeightedKeyword(keyword: keyword.keyword, score: baseScore + keyword.score)
                })
            }
            if let owner = item["owner"] as? [String: Any],
               let name = owner["name"] as? String {
                values.append(contentsOf: keywords(fromOwnerName: name).map { keyword in
                    BMusicWeightedKeyword(keyword: keyword, score: baseScore + 16)
                })
            }
            return values
        }
    }

    static func recommendations(from weightedKeywords: [BMusicWeightedKeyword]) -> [BMusicRecommendation] {
        var scores: [String: (keyword: String, score: Int)] = [:]
        for item in weightedKeywords {
            let normalized = item.keyword.lowercased()
            if let existing = scores[normalized] {
                scores[normalized] = (existing.keyword, existing.score + item.score)
            } else {
                scores[normalized] = (item.keyword, item.score)
            }
        }

        return scores.values
            .map { BMusicRecommendation(keyword: $0.keyword, score: $0.score) }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.keyword < rhs.keyword
                }
                return lhs.score > rhs.score
            }
    }

    private static func weightedKeywords(fromTitle title: String) -> [(keyword: String, score: Int)] {
        let cleaned = title.cleanedHTML()
        let quoted = extractQuotedKeywords(from: cleaned)
        if !quoted.isEmpty {
            return quoted.map { ($0, 22) }
        }

        let separators = CharacterSet(charactersIn: "｜|/-_【】[]（）()《》「」『』“”\"：:，,。· ")
        return cleaned
            .components(separatedBy: separators)
            .map(cleanKeyword)
            .filter(isUsefulKeyword)
            .prefix(1)
            .map { ($0, 4) }
    }

    private static func keywords(fromOwnerName name: String) -> [String] {
        let cleaned = cleanKeyword(name)
        guard isUsefulKeyword(cleaned), cleaned.count <= 12 else {
            return []
        }
        return [cleaned]
    }

    private static func extractQuotedKeywords(from text: String) -> [String] {
        let patterns = [
            #"《([^》]{2,18})》"#,
            #"「([^」]{2,18})」"#,
            #"『([^』]{2,18})』"#,
            #""([^"]{2,18})""#
        ]

        return patterns.flatMap { pattern in
            guard let regex = try? NSRegularExpression(pattern: pattern) else {
                return [String]()
            }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            return regex.matches(in: text, range: range).compactMap { match in
                guard let valueRange = Range(match.range(at: 1), in: text) else {
                    return nil
                }
                let value = cleanKeyword(String(text[valueRange]))
                return isUsefulKeyword(value) ? value : nil
            }
        }
    }

    private static func cleanKeyword(_ value: String) -> String {
        value
            .replacingOccurrences(of: #"(?i)\bcover\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\bmv\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\blive\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\bfull\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "翻唱", with: "")
            .replacingOccurrences(of: "完整版", with: "")
            .replacingOccurrences(of: "动态歌词", with: "")
            .replacingOccurrences(of: "现场", with: "")
            .replacingOccurrences(of: "原唱", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isUsefulKeyword(_ value: String) -> Bool {
        guard value.count >= 2, value.count <= 18 else {
            return false
        }
        let blocked = ["音乐", "歌曲", "合集", "高音质", "官方", "投稿", "视频", "字幕", "伴奏", "纯音乐"]
        return !blocked.contains(value)
    }
}

struct BMusicCachePreferences: Codable {
    var cachesRecentPlays = true
    var cachesFavorites = false
    var cachedPlaylistIDs: [UUID] = []
}

struct BMusicPlaybackPreferences: Codable {
    var balancesVolume = true
    var equalizerPreset: BMusicEqualizerPreset = .off

    enum CodingKeys: String, CodingKey {
        case balancesVolume
        case equalizerPreset
    }

    init(balancesVolume: Bool = true, equalizerPreset: BMusicEqualizerPreset = .off) {
        self.balancesVolume = balancesVolume
        self.equalizerPreset = equalizerPreset
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        balancesVolume = try container.decodeIfPresent(Bool.self, forKey: .balancesVolume) ?? true
        equalizerPreset = try container.decodeIfPresent(BMusicEqualizerPreset.self, forKey: .equalizerPreset) ?? .off
    }
}

final class BMusicPlaybackPreferencesStore {
    private let key = "b-music-playback-preferences-v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> BMusicPlaybackPreferences {
        guard let data = defaults.data(forKey: key),
              let preferences = try? JSONDecoder().decode(BMusicPlaybackPreferences.self, from: data)
        else {
            return BMusicPlaybackPreferences()
        }
        return preferences
    }

    func save(_ preferences: BMusicPlaybackPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else {
            return
        }
        defaults.set(data, forKey: key)
    }
}

final class BMusicCachePreferencesStore {
    private let key = "b-music-cache-preferences-v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> BMusicCachePreferences {
        guard let data = defaults.data(forKey: key),
              let preferences = try? JSONDecoder().decode(BMusicCachePreferences.self, from: data)
        else {
            return BMusicCachePreferences()
        }
        return preferences
    }

    func save(_ preferences: BMusicCachePreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else {
            return
        }
        defaults.set(data, forKey: key)
    }
}

final class BMusicLibraryStore {
    private let key = "b-music-library-v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> BMusicLibrarySnapshot {
        guard let data = defaults.data(forKey: key) else {
            return BMusicLibrarySnapshot()
        }

        do {
            return try JSONDecoder().decode(BMusicLibrarySnapshot.self, from: data)
        } catch {
            return BMusicLibrarySnapshot()
        }
    }

    func save(_ snapshot: BMusicLibrarySnapshot) {
        do {
            let data = try JSONEncoder().encode(snapshot)
            defaults.set(data, forKey: key)
        } catch {
            return
        }
    }
}

private extension [String: Any] {
    func intValue(for key: String) -> Int? {
        switch self[key] {
        case let value as Int:
            return value
        case let value as NSNumber:
            return value.intValue
        case let value as String:
            return Int(value)
        default:
            return nil
        }
    }
}

private extension Error {
    var isCancellation: Bool {
        if self is CancellationError {
            return true
        }

        let nsError = self as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }
}

extension String {
    func cleanedHTML() -> String {
        let noTags = replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": " "]
        guard let pattern = try? NSRegularExpression(pattern: "&(#(?:[xX][0-9a-fA-F]+|[0-9]+)|amp|quot|apos|lt|gt|nbsp);") else { return noTags }
        let original = noTags as NSString
        let result = NSMutableString(string: noTags)
        for match in pattern.matches(in: noTags, range: NSRange(location: 0, length: original.length)).reversed() {
            let entity = original.substring(with: match.range(at: 1))
            let replacement: String?
            if entity.hasPrefix("#") {
                let number = entity.dropFirst()
                let isHex = number.first == "x" || number.first == "X"
                let value = UInt32(isHex ? String(number.dropFirst()) : String(number), radix: isHex ? 16 : 10)
                replacement = value.flatMap(UnicodeScalar.init).flatMap { $0.value > 0 ? String($0) : nil }
            } else { replacement = entities[entity] }
            if let replacement { result.replaceCharacters(in: match.range, with: replacement) }
        }
        return (result as String).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func qrUIImage() -> UIImage? {
        guard let comma = firstIndex(of: ",") else {
            return nil
        }
        let base64 = String(self[index(after: comma)...])
        guard let data = Data(base64Encoded: base64) else {
            return nil
        }
        return UIImage(data: data)
    }

    var safeBackupFilename: String {
        let invalidCharacters = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = components(separatedBy: invalidCharacters)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        for character in cleaned {
            guard result.utf8.count + String(character).utf8.count <= 160 else { break }
            result.append(character)
        }
        return result.isEmpty ? "未命名列表" : result
    }

    var stableHash: Int {
        unicodeScalars.reduce(5381) { hash, scalar in
            ((hash << 5) &+ hash) &+ Int(scalar.value)
        }
    }
}

private extension Int64 {
    var bMusicByteSizeText: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: self)
    }
}

private extension UIImage {
    var averageColor: UIColor? {
        guard let inputImage = CIImage(image: self) else {
            return nil
        }

        let extentVector = CIVector(
            x: inputImage.extent.origin.x,
            y: inputImage.extent.origin.y,
            z: inputImage.extent.size.width,
            w: inputImage.extent.size.height
        )

        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: inputImage,
            kCIInputExtentKey: extentVector
        ]),
              let outputImage = filter.outputImage
        else {
            return nil
        }

        var bitmap = [UInt8](repeating: 0, count: 4)
        let context = CIContext(options: [.workingColorSpace: kCFNull as Any])
        context.render(
            outputImage,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: nil
        )

        return UIColor(
            red: CGFloat(bitmap[0]) / 255,
            green: CGFloat(bitmap[1]) / 255,
            blue: CGFloat(bitmap[2]) / 255,
            alpha: CGFloat(bitmap[3]) / 255
        )
    }
}

private extension UIColor {
    func bMusicAdjusted(saturation saturationMultiplier: CGFloat, brightness brightnessMultiplier: CGFloat) -> UIColor {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0

        if getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) {
            return UIColor(
                hue: hue,
                saturation: min(max(saturation * saturationMultiplier, 0), 1),
                brightness: min(max(brightness * brightnessMultiplier, 0), 1),
                alpha: alpha
            )
        }

        var white: CGFloat = 0
        if getWhite(&white, alpha: &alpha) {
            return UIColor(
                white: min(max(white * brightnessMultiplier, 0), 1),
                alpha: alpha
            )
        }

        return self
    }
}

private extension Double {
    var durationText: String {
        guard isFinite, self > 0 else {
            return "0:00"
        }
        let total = Int(self.rounded())
        let minutes = total / 60
        let seconds = total % 60
        return "\(minutes):\(String(format: "%02d", seconds))"
    }
}
