// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import Foundation
import SwiftUI

/// 全局状态：应用列表、搜索、布局、分页。
@MainActor
final class GridViewModel: ObservableObject {
    // MARK: - 数据

    /// 网格可见的应用（已排除隐藏项）。
    @Published private(set) var apps: [AppInfo] = []
    /// 被隐藏但仍安装的应用，供设置页恢复。
    @Published private(set) var hiddenApps: [AppInfo] = []
    @Published private(set) var layout: Layout = Layout()

    // MARK: - 搜索

    @Published var query: String = "" {
        didSet { scheduleSearch() }
    }
    /// 防抖后的实际查询词。
    @Published private(set) var effectiveQuery: String = ""
    @Published private(set) var searchResults: [AppInfo] = []

    // MARK: - 界面状态

    @Published private(set) var currentPage: Int = 0
    /// 网格容量（列 × 行）。只影响显示，布局重排由 setColumns 触发。
    @Published var pageCapacity: Int = 35
    /// 「在布局中显示」的高亮目标。
    @Published private(set) var highlightedPath: String?
    @Published private(set) var isDragging: Bool = false

    // MARK: - 依赖

    private let layoutStore: LayoutStore
    private let settings: AppSettings
    private let usage: UsageTracker
    private var searchEntries: [SearchIndex.Entry] = []
    private var appIndex: [String: AppInfo] = [:]
    private var searchTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    /// 是否已经用磁盘上的布局初始化过内存里的 layout；之后内存里的就是最新值。
    private var hasLoadedLayout = false

    init(layoutStore: LayoutStore = LayoutStore(),
         settings: AppSettings = .shared,
         usage: UsageTracker = .shared) {
        self.layoutStore = layoutStore
        self.settings = settings
        self.usage = usage
        pageCapacity = max(1, settings.gridColumns * settings.gridRows)
        refreshSortedApps(for: settings.sortMode)

        // 网格密度（列 × 行）变化时按新容量重排布局；排序方式变化时刷新显示。
        settings.$gridColumns
            .combineLatest(settings.$gridRows)
            .dropFirst()
            .sink { [weak self] _ in self?.repackLayout() }
            .store(in: &cancellables)
        // $sortMode 在 didSet 之前发出，此时 settings.sortMode 还是旧值，要用传进来的新值重排。
        settings.$sortMode
            .sink { [weak self] mode in
                self?.refreshSortedApps(for: mode)
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    // MARK: - 扫描与同步

    /// 后台扫描应用并对齐布局（红线：主线程零磁盘 IO）。
    func reload(repack: Bool = false) {
        let capacity = pageCapacity
        // 只有首次 reload 需要从磁盘读布局；之后内存里的 layout 就是最新值（任何变更都立即
        // 持久化过），不必再读盘，更不该在主线程同步读、排队等写队列。
        let needsDiskLoad = !hasLoadedLayout
        let store = layoutStore
        Task.detached(priority: .userInitiated) {
            var stored: Layout?
            if needsDiskLoad { stored = await store.loadAsync() }
            let scanned = AppScanner.scan()
            await self.applyScan(scanned, stored: stored, capacity: capacity, repack: repack)
        }
    }

    private func applyScan(_ scanned: [AppInfo],
                           stored: Layout?,
                           capacity: Int,
                           repack: Bool) {
        // 以主线程当前的布局为准对齐，而不是扫描前读到的快照：扫描要几百毫秒，
        // 这期间用户可能已经拖拽或改过分组，旧快照会把这些改动顶掉，
        // 下一次 persist() 再把旧快照写回磁盘，手工布局就永久丢了。
        let base = hasLoadedLayout ? layout : (stored ?? layout)
        hasLoadedLayout = true
        let result = Self.alignedLayout(base: base, scanned: scanned, capacity: capacity, repack: repack)
        self.apps = result.visible
        self.hiddenApps = result.hidden
        self.layout = result.layout
        self.searchEntries = SearchIndex.build(from: result.visible)
        self.appIndex = Dictionary(uniqueKeysWithValues: result.visible.map { ($0.path, $0) })
        refreshSortedApps(for: settings.sortMode)
        clampCurrentPage()
        recomputeSearchResults()
        prefetchIcons()
    }

    /// 纯函数：用扫描结果对齐布局，并按隐藏名单拆分可见 / 隐藏的应用。供单测。
    static func alignedLayout(base: Layout, scanned: [AppInfo], capacity: Int, repack: Bool)
        -> (layout: Layout, visible: [AppInfo], hidden: [AppInfo]) {
        let hiddenSet = Set(base.hiddenPaths)
        let visible = scanned.filter { !hiddenSet.contains($0.path) }
        let hidden = scanned.filter { hiddenSet.contains($0.path) }
        // 旧版本的页容量可能比现在的网格大（例如旧布局一页 77 个、现在只有 35 个格子），
        // 必须整页重排，否则一页会溢出屏幕。
        let needsRepack = repack || base.pages.contains { $0.items.count > capacity }
        let layout = LayoutMutations.reconcile(base, with: visible, capacity: capacity, repack: needsRepack)
        return (layout, visible, hidden)
    }

    /// 预热当前页图标，避免面板呼出后才逐个读盘（按固定的渲染尺寸缓存）。
    func prefetchIcons() {
        let targets = pageItems.flatMap { item in
            item.appPaths.compactMap { path -> (path: String, revision: Double)? in
                guard let app = appIndex[path] else { return nil }
                return (app.path, app.revision)
            }
        }
        guard !targets.isEmpty else { return }
        let size = IconCache.renderSize
        prefetchTask?.cancel()
        prefetchTask = Task.detached(priority: .userInitiated) {
            for target in targets {
                guard !Task.isCancelled else { return }
                _ = await IconCache.shared.loadIcon(for: target.path, revision: target.revision, size: size)
            }
        }
    }

    // MARK: - 查询辅助

    func app(at path: String) -> AppInfo? {
        appIndex[path]
    }

    /// 文件夹显示名：自定义标题优先，否则用首个成员名。
    func folderTitle(_ folder: Folder) -> String {
        if !folder.title.trimmingCharacters(in: .whitespaces).isEmpty { return folder.title }
        if let first = folder.appPaths.first, let app = appIndex[first] { return app.name }
        return "文件夹"
    }

    func members(of folder: Folder) -> [AppInfo] {
        folder.appPaths.compactMap { appIndex[$0] }
    }

    /// 该 app 是否在文件夹里。
    func isHidden(_ path: String) -> Bool {
        layout.hiddenPaths.contains(path)
    }

    // MARK: - 分页

    var pageCount: Int {
        if !effectiveQuery.isEmpty { return 1 }
        if settings.sortMode == .manual {
            return max(layout.pages.count, 1)
        }
        let capacity = max(1, pageCapacity)
        return max(1, Int(ceil(Double(sortedApps.count) / Double(capacity))))
    }

    /// 当前页的布局项。
    var pageItems: [LayoutItem] {
        if !effectiveQuery.isEmpty {
            return searchResults.map { .app(path: $0.path) }
        }
        return items(forPage: currentPage)
    }

    /// 某一页的布局项（页码越界返回空）。跟手翻页需要同时渲染相邻页。
    func items(forPage page: Int) -> [LayoutItem] {
        guard page >= 0, page < pageCount else { return [] }
        if settings.sortMode == .manual {
            guard layout.pages.indices.contains(page) else { return [] }
            return layout.pages[page].items
        }
        let capacity = max(1, pageCapacity)
        let start = page * capacity
        guard start < sortedApps.count else { return [] }
        return sortedApps[start..<min(start + capacity, sortedApps.count)].map { .app(path: $0.path) }
    }

    /// 非手动排序时的应用顺序。缓存起来：视图一次求值会取它好几次（页数、相邻三页），
    /// 而比较器在「最近使用时间相同」时会落到 localizedStandardCompare——新机器上所有 app 都是 0，
    /// 等于每次比较都走最慢路径。apps、排序方式或使用记录变化时才重算。
    private(set) var sortedApps: [AppInfo] = []

    private func refreshSortedApps(for mode: AppSortMode) {
        sortedApps = usage.sorted(apps, by: mode)
    }

    /// 最近一次翻页方向：1 = 往后翻（下一页），-1 = 往前翻。
    /// 不标 @Published：它总是在 currentPage 之前赋值，随 currentPage 的更新一起被读取。
    private(set) var pageTurnDirection: Int = 1

    /// 跟手翻页的横向偏移（点）：0 = 当前页居中，负值 = 正在露出下一页。
    @Published private(set) var pagePan: CGFloat = 0
    /// 翻页视口宽度（网格视图写入），用于计算跟手偏移的沉降目标。
    var pageViewportWidth: CGFloat = 0

    /// 瞬时跳页：布局 reconcile、拖拽定位等内部路径用，不播翻页动画。
    func goToPage(_ index: Int) {
        let count = pageCount
        let target = min(max(index, 0), count - 1)
        if target != currentPage {
            pageTurnDirection = target > currentPage ? 1 : -1
            pagePan = 0
            currentPage = target
            prefetchIcons()
        }
    }

    /// 带动画的翻页：键盘、页点、滚轮走这里。
    func turnPage(to index: Int) { settlePan(to: index) }

    func nextPage() { turnPage(to: currentPage + 1) }
    func previousPage() { turnPage(to: currentPage - 1) }

    // MARK: - 跟手翻页

    /// 双指滑动驱动页面跟手移动；第一页右拖、最后一页左拖时橡皮筋阻尼。
    func updatePagePan(by delta: CGFloat) {
        var pan = pagePan + delta
        let atFirst = currentPage <= 0
        let atLast = currentPage >= pageCount - 1
        if (atFirst && pan > 0) || (atLast && pan < 0) {
            pan = pagePan + delta * 0.3
        }
        pagePan = pan
    }

    /// 手指抬起：按偏移量与速度决定目标页，弹簧沉降到位。
    func endPagePan(velocity: CGFloat) {
        let width = max(pageViewportWidth, 1)
        var target = currentPage
        if pagePan <= -width * 0.22 || velocity <= -700 {
            target += 1
        } else if pagePan >= width * 0.22 || velocity >= 700 {
            target -= 1
        }
        settlePan(to: target)
    }

    /// 翻页沉降：先提交目标页、再按位移补偿 pagePan——条带重排后视觉位置连续，
    /// 然后一次弹簧动画把偏移归零，新页滑入到位。
    private func settlePan(to target: Int) {
        let clamped = min(max(target, 0), pageCount - 1)
        if clamped != currentPage {
            pageTurnDirection = clamped > currentPage ? 1 : -1
            pagePan += CGFloat(clamped - currentPage) * pageViewportWidth
            currentPage = clamped
            prefetchIcons()
        }
        // 减弱动态效果时用短淡入替代弹簧，避免大面积位移动画
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            withAnimation(.easeInOut(duration: 0.12)) {
                pagePan = 0
            }
        } else {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) {
                pagePan = 0
            }
        }
    }

    private func clampCurrentPage() {
        currentPage = min(max(currentPage, 0), pageCount - 1)
    }

    /// 网格密度变化后按「列 × 行」重排布局。
    func repackLayout() {
        pageCapacity = max(1, settings.gridColumns * settings.gridRows)
        layout = LayoutMutations.reflow(layout.allItems, capacity: pageCapacity, in: layout)
        persist()
        clampCurrentPage()
    }

    /// 定位文件夹所在页。
    func locateFolder(_ id: UUID) {
        if settings.sortMode != .manual {
            settings.sortMode = .manual
        }
        clearSearch()
        guard let loc = LayoutMutations.locate("folder:\(id.uuidString)", in: layout) else { return }
        goToPage(loc.page)
    }

    // MARK: - 拖拽中的边缘翻页

    /// 拖拽状态变化：靠近屏幕左右边缘时自动翻页（红线：边缘自动翻页）。
    func setDragging(_ dragging: Bool) {
        guard isDragging != dragging else { return }
        isDragging = dragging
        if dragging {
            startEdgePaging()
        } else {
            stopEdgePaging()
        }
    }

    private var edgeTimer: Timer?

    private func startEdgePaging() {
        edgeTimer?.invalidate()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkEdgePaging() }
        }
        RunLoop.main.add(timer, forMode: .common)
        edgeTimer = timer
    }

    private func stopEdgePaging() {
        edgeTimer?.invalidate()
        edgeTimer = nil
    }

    private func checkEdgePaging() {
        guard isDragging else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return }
        let frame = screen.frame
        let threshold: CGFloat = 120
        // 拖拽中翻页用瞬时跳页：拖着图标时不播跟手动画，避免视觉混乱。
        if mouse.x < frame.minX + threshold {
            goToPage(currentPage - 1)
        } else if mouse.x > frame.maxX - threshold {
            goToPage(currentPage + 1)
        }
    }

    // MARK: - 搜索

    private func scheduleSearch() {
        searchTask?.cancel()
        let text = query
        let delay = UInt64(max(0, settings.searchDebounceMs)) * 1_000_000
        searchTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            self?.effectiveQuery = text.trimmingCharacters(in: .whitespaces)
            self?.recomputeSearchResults()
        }
    }

    private func recomputeSearchResults() {
        if effectiveQuery.isEmpty {
            searchResults = []
        } else {
            searchResults = SearchIndex.filter(searchEntries, query: effectiveQuery)
        }
    }

    /// 清空搜索，回到网格。
    func clearSearch() {
        query = ""
        effectiveQuery = ""
        searchResults = []
    }

    /// 「在布局中显示」：跳到 app 所在页并高亮。
    func locateInLayout(path: String) {
        if settings.sortMode != .manual {
            settings.sortMode = .manual
        }
        clearSearch()
        guard let location = LayoutMutations.locateApp(path, in: layout) else {
            highlightedPath = nil
            return
        }
        goToPage(location.page)
        highlightedPath = path
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self?.highlightedPath = nil
        }
    }

    // MARK: - 启动

    func launch(_ app: AppInfo) {
        usage.record(app.path)
        // 启动会改变「最近使用 / 使用频率」的排序
        refreshSortedApps(for: settings.sortMode)
        NSWorkspace.shared.open(URL(fileURLWithPath: app.path))
    }

    func launchItem(_ item: LayoutItem) {
        switch item {
        case .app(let path):
            if let app = app(at: path) { launch(app) }
        case .folder:
            break
        }
    }

    // MARK: - 右键菜单

    func revealInFinder(_ app: AppInfo) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
    }

    /// 移到废纸篓（卸载）。
    /// `trashItem` 是同步磁盘操作且可能阻塞数秒，必须放后台线程（红线：主线程零磁盘 IO）。
    /// 失败时（常见于 /Applications 下需要管理员权限的 app）把错误透传给 `onFailure`，
    /// 由调用方给出显式反馈——不能静默，否则用户体感就是「点了没反应」。
    func uninstall(_ app: AppInfo, onFailure: (@MainActor (Error) -> Void)? = nil) {
        let url = URL(fileURLWithPath: app.path)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                await self?.uninstallFailed(app, error: error, onFailure: onFailure)
                return
            }
            await self?.uninstallSucceeded(app)
        }
    }

    private func uninstallSucceeded(_ app: AppInfo) {
        // 布局保持原子落盘；图标从网格移除后 reScan 对齐。
        layout = LayoutMutations.removeApp(app.path, from: layout)
        persist()
        reload()
    }

    private func uninstallFailed(_ app: AppInfo, error: Error, onFailure: (@MainActor (Error) -> Void)?) {
        // 布局保持原样，图标不丢位置。
        if let onFailure {
            onFailure(error)
        } else {
            revealInFinder(app)
        }
    }

    func hide(_ app: AppInfo) {
        layout = LayoutMutations.hide([app.path], in: layout)
        persist()
        reload()
    }

    func unhide(_ app: AppInfo) {
        layout = LayoutMutations.unhide([app.path], in: layout)
        persist()
        reload(repack: true)
    }

    /// 重命名文件夹。
    func renameFolder(_ id: UUID, to title: String) {
        layout = LayoutMutations.renameFolder(id, to: title, in: layout)
        persist()
    }

    /// 解散文件夹，成员回到网格。
    func dissolveFolder(_ id: UUID) {
        layout = LayoutMutations.dissolveFolder(id, in: layout)
        persist()
    }

    /// 把 app 移出文件夹。
    func removeFromFolder(_ path: String, folder id: UUID) {
        var updated = layout
        if let loc = LayoutMutations.locateApp(path, in: updated) {
            updated = LayoutMutations.removeApp(path, from: updated)
            updated = LayoutMutations.insertApp(path, atPage: loc.page, atIndex: loc.index, in: updated)
            layout = updated
            persist()
        }
    }

    /// 清空布局，恢复自动排列。
    func resetLayout() {
        layout = Layout()
        hasLoadedLayout = true
        persist()
        reload(repack: true)
    }

    // MARK: - 拖拽

    /// 处理一次落点。
    func applyDrop(_ payload: DragPayload, _ intent: DropIntent) {
        switch payload {
        case .app(let path, _, _):
            applyAppDrop(path: path, intent: intent)
        case .folder(let id, _, _):
            applyFolderDrop(id: id, intent: intent)
        }
        persist()
        clampCurrentPage()
    }

    private func applyAppDrop(path: String, intent: DropIntent) {
        switch intent {
        case .insertBefore(let page, let index):
            layout = LayoutMutations.moveApp(path, toPage: page, toIndex: index, in: layout)
        case .insertAfter(let page, let index):
            layout = LayoutMutations.moveApp(path, toPage: page, toIndex: index + 1, in: layout)
        case .merge(let page, let index):
            guard layout.pages.indices.contains(page),
                  layout.pages[page].items.indices.contains(index) else { return }
            switch layout.pages[page].items[index] {
            case .folder(let folder):
                layout = LayoutMutations.addApp(path, toFolder: folder.id, in: layout)
            case .app(let targetPath):
                if targetPath == path { return }
                let (updated, _) = LayoutMutations.createFolder(
                    appPaths: [path, targetPath], title: "", atPage: page, atIndex: index, in: layout
                )
                layout = updated
            }
        }
    }

    private func applyFolderDrop(id: UUID, intent: DropIntent) {
        switch intent {
        case .insertBefore(let page, let index):
            layout = LayoutMutations.moveFolder(id, toPage: page, toIndex: index, in: layout)
        case .insertAfter(let page, let index):
            layout = LayoutMutations.moveFolder(id, toPage: page, toIndex: index + 1, in: layout)
        case .merge(let page, let index):
            guard layout.pages.indices.contains(page),
                  layout.pages[page].items.indices.contains(index) else { return }
            switch layout.pages[page].items[index] {
            case .folder(let targetFolder):
                layout = LayoutMutations.mergeFolder(id, into: targetFolder.id, in: layout)
            case .app(let targetPath):
                let source = LayoutMutations.folder(id: id, from: layout)
                var members = source.appPaths
                members.append(targetPath)
                let (updated, _) = LayoutMutations.createFolder(
                    appPaths: members, title: source.title, atPage: page, atIndex: index, in: layout
                )
                layout = updated
            }
        }
    }

    /// 拖到网格空白处：放到当前页末尾。
    func dropOnEmptyArea(_ payload: DragPayload) {
        let page = currentPage
        switch payload {
        case .app(let path, _, _):
            layout = LayoutMutations.moveApp(path, toPage: page, toIndex: layout.pages[page].items.count, in: layout)
        case .folder(let id, _, _):
            layout = LayoutMutations.moveFolder(id, toPage: page, toIndex: layout.pages[page].items.count, in: layout)
        }
        persist()
    }

    /// 在当前页后面插入一个空白页（拖到空白区新建页）。
    func insertEmptyPage() {
        layout = LayoutMutations.insertPage(after: currentPage, in: layout)
        persist()
        goToPage(currentPage + 1)
    }

    // MARK: - 持久化

    private func persist() {
        layoutStore.saveInBackground(layout)
    }

    /// 导出布局备份。
    func exportLayoutData() throws -> Data {
        try layoutStore.exportData(layout)
    }

    /// 导入布局备份。
    func importLayoutData(_ data: Data) throws {
        layout = try layoutStore.importData(data)
        hasLoadedLayout = true
        persist()
        reload(repack: true)
    }

    /// 导入旧版启动台布局数据库。读库在后台线程，调用处 await 即可。
    func importLegacyLayout(from url: URL) async throws {
        let imported = try await Task.detached(priority: .userInitiated) {
            try LegacyLaunchpadImporter.importLayout(from: url)
        }.value
        layout = imported
        hasLoadedLayout = true
        persist()
        reload(repack: true)
    }
}
