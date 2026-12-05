// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import GridCore

@Suite("布局操作")
struct LayoutMutationsTests {
    private func app(_ name: String) -> AppInfo {
        AppInfo(name: name, path: "/Applications/\(name).app")
    }

    private func layout(_ paths: [String]) -> Layout {
        Layout(pages: [LayoutPage(items: paths.map { .app(path: $0) })])
    }

    @Test("v1 扁平布局迁移成单页")
    func migrateV1() {
        let old = Layout(version: 1, pages: [], hiddenPaths: [], orderedPaths: ["/a.app", "/b.app"])
        let migrated = LayoutMutations.migrate(old)
        #expect(migrated.pages.count == 1)
        #expect(migrated.pages[0].items.count == 2)
        #expect(migrated.orderedPaths.isEmpty)
    }

    @Test("移动 app 会改变顺序")
    func moveApp() {
        let result = LayoutMutations.moveApp("/b.app", toPage: 0, toIndex: 0, in: layout(["/a.app", "/b.app"]))
        #expect(result.pages[0].items.map(\.appPaths) == [["/b.app"], ["/a.app"]])
    }

    @Test("跨页移动")
    func moveAcrossPages() {
        var base = layout(["/a.app", "/b.app"])
        base.pages.append(LayoutPage())
        let result = LayoutMutations.moveApp("/a.app", toPage: 1, toIndex: 0, in: base)
        #expect(result.pages[0].items.count == 1)
        #expect(result.pages[1].items.map(\.appPaths) == [["/a.app"]])
    }

    @Test("新建文件夹把两个 app 收进去")
    func createFolder() {
        let result = LayoutMutations.createFolder(appPaths: ["/a.app", "/b.app"],
                                                 title: "",
                                                 atPage: 0,
                                                 atIndex: 0,
                                                 in: layout(["/a.app", "/b.app"]))
        let items = result.0.pages[0].items
        #expect(items.count == 1)
        guard case .folder(let folder) = items[0] else {
            Issue.record("应当生成文件夹")
            return
        }
        #expect(folder.appPaths == ["/a.app", "/b.app"])
    }

    @Test("加入已有文件夹")
    func addToFolder() {
        let (withFolder, id) = LayoutMutations.createFolder(appPaths: ["/a.app"],
                                                             title: "",
                                                             atPage: 0,
                                                             atIndex: 0,
                                                             in: layout(["/a.app", "/b.app"]))
        let result = LayoutMutations.addApp("/b.app", toFolder: id, in: withFolder)
        guard case .folder(let folder) = result.pages[0].items[0] else {
            Issue.record("应当保持为文件夹")
            return
        }
        #expect(folder.appPaths == ["/a.app", "/b.app"])
    }

    @Test("合并文件夹")
    func mergeFolders() {
        var base = layout(["/a.app", "/b.app", "/c.app"])
        let (first, firstID) = LayoutMutations.createFolder(appPaths: ["/a.app"], title: "一",
                                                             atPage: 0, atIndex: 0, in: base)
        base = first
        let (second, secondID) = LayoutMutations.createFolder(appPaths: ["/b.app"], title: "二",
                                                              atPage: 0, atIndex: 1, in: base)
        let merged = LayoutMutations.mergeFolder(secondID, into: firstID, in: second)
        // 合并后剩一个文件夹 + 未参与合并的 /c.app
        #expect(merged.pages[0].items.count == 2)
        guard case .folder(let folder) = merged.pages[0].items[0] else {
            Issue.record("应当合并为一个文件夹")
            return
        }
        #expect(folder.appPaths == ["/a.app", "/b.app"])
        #expect(merged.pages[0].items[1].appPaths == ["/c.app"])
    }

    @Test("解散文件夹后成员回到原位")
    func dissolveFolder() {
        let (withFolder, id) = LayoutMutations.createFolder(appPaths: ["/a.app", "/b.app"],
                                                             title: "",
                                                             atPage: 0,
                                                             atIndex: 0,
                                                             in: layout(["/a.app", "/b.app"]))
        let dissolved = LayoutMutations.dissolveFolder(id, in: withFolder)
        #expect(dissolved.pages[0].items.map(\.appPaths) == [["/a.app"], ["/b.app"]])
    }

    @Test("隐藏与取消隐藏")
    func hideUnhide() {
        let hidden = LayoutMutations.hide(["/a.app"], in: layout(["/a.app"]))
        #expect(hidden.hiddenPaths == ["/a.app"])
        let restored = LayoutMutations.unhide(["/a.app"], in: hidden)
        #expect(restored.hiddenPaths.isEmpty)
    }

    @Test("按容量重新分页")
    func reflow() {
        let items = (0..<7).map { LayoutItem.app(path: "/app\($0).app") }
        let result = LayoutMutations.reflow(items, capacity: 3, in: Layout())
        #expect(result.pages.count == 3)
        #expect(result.pages[0].items.count == 3)
        #expect(result.pages[2].items.count == 1)
    }

    @Test("空页会被回收")
    func removeEmptyPages() {
        var base = layout(["/a.app"])
        base.pages.append(LayoutPage())
        let result = LayoutMutations.removeEmptyPages(in: base)
        #expect(result.pages.count == 1)
    }

    @Test("同步：剔除已卸载的应用并补上新装的")
    func reconcile() {
        let base = layout(["/Applications/A.app", "/gone.app"])
        let result = LayoutMutations.reconcile(base, with: [app("A"), app("New")], capacity: 10)
        let paths = result.allItems.flatMap(\.appPaths)
        #expect(!paths.contains("/gone.app"))
        #expect(paths.contains("/Applications/A.app"))
        #expect(paths.contains("/Applications/New.app"))
    }

    @Test("同步时按容量分页")
    func reconcileRepack() {
        let base = layout(["/a.app"])
        let apps = (0..<5).map { app("App\($0)") }
        let result = LayoutMutations.reconcile(base, with: apps, capacity: 2, repack: true)
        #expect(result.pages.count == 3)
    }
}
