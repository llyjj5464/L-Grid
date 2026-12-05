// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// 布局的纯函数操作集合。全部为值语义，方便单测与撤销。
enum LayoutMutations {
    // MARK: - 迁移

    /// v1（扁平顺序表）迁移到 v2（分页 + 文件夹）。
    static func migrate(_ layout: Layout) -> Layout {
        var migrated = layout
        migrated.version = Layout.currentVersion
        if migrated.pages.isEmpty && !migrated.orderedPaths.isEmpty {
            migrated.pages = [LayoutPage(items: migrated.orderedPaths.map { .app(path: $0) })]
        }
        migrated.orderedPaths = []
        return migrated
    }

    // MARK: - 查询

    /// 定位一个布局项（app 或文件夹）所在的页与页内序号。
    static func locate(_ itemID: String, in layout: Layout) -> (page: Int, index: Int)? {
        for (pageIndex, page) in layout.pages.enumerated() {
            if let index = page.items.firstIndex(where: { $0.id == itemID }) {
                return (pageIndex, index)
            }
        }
        return nil
    }

    /// 定位一个 app 所在的位置；文件夹成员返回所在文件夹的 id。
    static func locateApp(_ path: String, in layout: Layout) -> (page: Int, index: Int, folder: UUID?)? {
        for (pageIndex, page) in layout.pages.enumerated() {
            for (itemIndex, item) in page.items.enumerated() {
                switch item {
                case .app(let itemPath) where itemPath == path:
                    return (pageIndex, itemIndex, nil)
                case .folder(let folder) where folder.appPaths.contains(path):
                    return (pageIndex, itemIndex, folder.id)
                default:
                    continue
                }
            }
        }
        return nil
    }

    // MARK: - 增删

    /// 从任意位置移除一个 app（直接格子或文件夹成员）。文件夹被掏空则一并删除。
    @discardableResult
    static func removeApp(_ path: String, from layout: Layout) -> Layout {
        var result = layout
        for pageIndex in result.pages.indices {
            guard let itemIndex = result.pages[pageIndex].items
                .firstIndex(where: { $0.appPaths.contains(path) }) else { continue }

            switch result.pages[pageIndex].items[itemIndex] {
            case .app:
                result.pages[pageIndex].items.remove(at: itemIndex)
            case .folder(var folder):
                folder.appPaths.removeAll { $0 == path }
                if folder.isEmpty {
                    result.pages[pageIndex].items.remove(at: itemIndex)
                } else {
                    result.pages[pageIndex].items[itemIndex] = .folder(folder)
                }
            }
            break
        }
        return result
    }

    /// 把一个 app 插入到指定页的指定位置。
    static func insertApp(_ path: String, atPage pageIndex: Int, atIndex itemIndex: Int, in layout: Layout) -> Layout {
        var result = layout
        guard result.pages.indices.contains(pageIndex) else { return result }
        let target = min(max(itemIndex, 0), result.pages[pageIndex].items.count)
        result.pages[pageIndex].items.insert(.app(path: path), at: target)
        return result
    }

    /// 在指定页插入一个布局项（文件夹）。
    static func insert(_ item: LayoutItem, atPage pageIndex: Int, atIndex itemIndex: Int, in layout: Layout) -> Layout {
        var result = layout
        guard result.pages.indices.contains(pageIndex) else { return result }
        let target = min(max(itemIndex, 0), result.pages[pageIndex].items.count)
        result.pages[pageIndex].items.insert(item, at: target)
        return result
    }

    // MARK: - 移动

    /// 移动 app 到目标页目标位。
    static func moveApp(_ path: String, toPage pageIndex: Int, toIndex itemIndex: Int, in layout: Layout) -> Layout {
        var result = layout
        let source = locateApp(path, in: result)
        result = removeApp(path, from: result)
        var target = itemIndex
        if let source, source.page == pageIndex, source.folder == nil, source.index < itemIndex {
            target -= 1
        }
        return insertApp(path, atPage: pageIndex, atIndex: target, in: result)
    }

    /// 移动文件夹到目标页目标位。
    static func moveFolder(_ id: UUID, toPage pageIndex: Int, toIndex itemIndex: Int, in layout: Layout) -> Layout {
        var result = layout
        let definition = folder(id: id, from: layout)
        let source = locate("folder:\(id.uuidString)", in: result)
        // 先摘掉再插入，位置随之变化。
        if let source {
            result.pages[source.page].items.remove(at: source.index)
        }
        var target = itemIndex
        if let source, source.page == pageIndex, source.index < itemIndex {
            target -= 1
        }
        return insert(.folder(definition), atPage: pageIndex, atIndex: target, in: result)
    }

    /// 取出文件夹定义。
    static func folder(id: UUID, from layout: Layout) -> Folder {
        for item in layout.allItems {
            if case .folder(let folder) = item, folder.id == id { return folder }
        }
        return Folder(id: id)
    }

    // MARK: - 文件夹

    /// 用一组 app 在指定位置新建文件夹，返回新布局与新文件夹 id。
    static func createFolder(appPaths: [String], title: String, atPage pageIndex: Int, atIndex itemIndex: Int, in layout: Layout) -> (Layout, UUID) {
        var result = layout
        let newFolder = Folder(title: title, appPaths: appPaths)
        for path in appPaths {
            result = removeApp(path, from: result)
        }
        var target = itemIndex
        // 被移走的 app 若在目标页且排在目标位之前，插入点要前移。
        let removedBefore = layout.pages.indices.contains(pageIndex)
            ? layout.pages[pageIndex].items.prefix(itemIndex)
                .filter { $0.appPaths.contains { appPaths.contains($0) } }.count
            : 0
        target -= removedBefore
        result = insert(.folder(newFolder), atPage: pageIndex, atIndex: target, in: result)
        return (result, newFolder.id)
    }

    /// 把 app 加入已有文件夹。
    static func addApp(_ path: String, toFolder id: UUID, in layout: Layout) -> Layout {
        var result = removeApp(path, from: layout)
        for pageIndex in result.pages.indices {
            for itemIndex in result.pages[pageIndex].items.indices {
                if case .folder(var folder) = result.pages[pageIndex].items[itemIndex], folder.id == id {
                    folder.appPaths.append(path)
                    result.pages[pageIndex].items[itemIndex] = .folder(folder)
                    return result
                }
            }
        }
        return result
    }

    /// 合并文件夹：把 source 的成员并入 target，删除 source。
    static func mergeFolder(_ source: UUID, into target: UUID, in layout: Layout) -> Layout {
        guard source != target else { return layout }
        var result = layout
        let sourceFolder = folder(id: source, from: layout)
        let targetFolder = folder(id: target, from: layout)
        guard !targetFolder.isEmpty || !sourceFolder.isEmpty else { return result }

        var merged = targetFolder
        merged.appPaths.append(contentsOf: sourceFolder.appPaths.filter { !merged.appPaths.contains($0) })
        if merged.title.isEmpty { merged.title = targetFolder.title }

        // 先把 source 位置摘掉，再用合并后的定义替换 target。
        if let loc = locate("folder:\(source.uuidString)", in: result) {
            result.pages[loc.page].items.remove(at: loc.index)
        }
        if let loc = locate("folder:\(target.uuidString)", in: result) {
            result.pages[loc.page].items[loc.index] = .folder(merged)
        }
        return result
    }

    /// 解散文件夹：成员回到文件夹原来的位置。
    static func dissolveFolder(_ id: UUID, in layout: Layout) -> Layout {
        var result = layout
        guard let loc = locate("folder:\(id.uuidString)", in: result) else { return result }
        let dissolved = folder(id: id, from: layout)
        result.pages[loc.page].items.remove(at: loc.index)
        let target = min(loc.index, result.pages[loc.page].items.count)
        for (offset, path) in dissolved.appPaths.enumerated() {
            result.pages[loc.page].items.insert(.app(path: path), at: target + offset)
        }
        return result
    }

    /// 文件夹重命名。
    static func renameFolder(_ id: UUID, to title: String, in layout: Layout) -> Layout {
        var result = layout
        for pageIndex in result.pages.indices {
            for itemIndex in result.pages[pageIndex].items.indices {
                if case .folder(var folder) = result.pages[pageIndex].items[itemIndex], folder.id == id {
                    folder.title = title
                    result.pages[pageIndex].items[itemIndex] = .folder(folder)
                    return result
                }
            }
        }
        return result
    }

    // MARK: - 隐藏

    /// 隐藏 app（从网格移除，但保留在布局里以便恢复）。
    static func hide(_ paths: [String], in layout: Layout) -> Layout {
        var result = layout
        for path in paths where !result.hiddenPaths.contains(path) {
            result.hiddenPaths.append(path)
        }
        return result
    }

    /// 取消隐藏。
    static func unhide(_ paths: [String], in layout: Layout) -> Layout {
        var result = layout
        result.hiddenPaths.removeAll { paths.contains($0) }
        return result
    }

    // MARK: - 分页

    /// 新建一页并插到指定页之后。
    static func insertPage(after pageIndex: Int, in layout: Layout) -> Layout {
        var result = layout
        let target = min(max(pageIndex + 1, 0), result.pages.count)
        result.pages.insert(LayoutPage(), at: target)
        return result
    }

    /// 删除空页；至少保留一页。
    static func removeEmptyPages(in layout: Layout) -> Layout {
        guard layout.pages.count > 1 else { return layout }
        var result = layout
        result.pages.removeAll { $0.items.isEmpty }
        if result.pages.isEmpty { result.pages = [LayoutPage()] }
        return result
    }

    /// 把一批布局项按页容量重新分页。
    static func reflow(_ items: [LayoutItem], capacity: Int, in layout: Layout) -> Layout {
        let perPage = max(1, capacity)
        var result = layout
        var pages: [LayoutPage] = []
        var current = LayoutPage()
        for item in items {
            if current.items.count >= perPage {
                pages.append(current)
                current = LayoutPage()
            }
            current.items.append(item)
        }
        if !current.items.isEmpty { pages.append(current) }
        if pages.isEmpty { pages = [LayoutPage()] }
        result.pages = pages
        return result
    }

    // MARK: - 与已安装应用对齐

    /// 用已安装应用列表校正布局：剔除已卸载的、补上新装的。
    ///
    /// - Parameter repack: 是否按页容量重排。首次铺排或用户改网格密度时为 true，
    ///   日常同步只做增删，避免每次扫描都打乱用户分页。
    static func reconcile(_ layout: Layout, with apps: [AppInfo], capacity: Int, repack: Bool = false) -> Layout {
        let installed = Set(apps.map(\.path))
        var result = layout

        for pageIndex in result.pages.indices {
            var kept: [LayoutItem] = []
            for item in result.pages[pageIndex].items {
                switch item {
                case .app(let path):
                    if installed.contains(path) { kept.append(item) }
                case .folder(var folder):
                    folder.appPaths = folder.appPaths.filter { installed.contains($0) }
                    if !folder.isEmpty { kept.append(.folder(folder)) }
                }
            }
            result.pages[pageIndex].items = kept
        }

        // 布局里没有的新 app 追加到末尾。
        let placed = Set(result.allItems.flatMap(\.appPaths))
        let newcomers = apps.filter { !placed.contains($0.path) }
        if !newcomers.isEmpty {
            if result.pages.isEmpty { result.pages = [LayoutPage()] }
            result.pages[result.pages.count - 1].items.append(contentsOf: newcomers.map { .app(path: $0.path) })
        }

        result = removeEmptyPages(in: result)

        if repack {
            result = reflow(result.allItems, capacity: capacity, in: result)
        } else {
            // 末页超容量时溢出到新页，保持页码连续。
            var overflow: [LayoutItem] = []
            while let last = result.pages.last, last.items.count > max(1, capacity) {
                let keep = max(1, capacity)
                let page = result.pages[result.pages.count - 1]
                result.pages[result.pages.count - 1].items = Array(page.items.prefix(keep))
                overflow = Array(page.items.dropFirst(keep)) + overflow
            }
            for chunk in stride(from: 0, to: overflow.count, by: max(1, capacity)) {
                let end = min(chunk + max(1, capacity), overflow.count)
                result.pages.append(LayoutPage(items: Array(overflow[chunk..<end])))
            }
        }
        return result
    }
}
