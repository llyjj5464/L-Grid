// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import GridCore

@Suite("布局持久化")
struct LayoutStoreTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("layout-\(UUID().uuidString).json")
    }

    @Test("保存后能读回")
    func roundTrip() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let store = LayoutStore(fileURL: url)
        let layout = Layout(pages: [LayoutPage(items: [.app(path: "/a.app"),
                                                      .folder(Folder(title: "组", appPaths: ["/b.app"]))])])
        store.save(layout)

        let loaded = store.load()
        #expect(loaded.pages.count == 1)
        #expect(loaded.pages[0].items.count == 2)
        #expect(loaded.version == Layout.currentVersion)
    }

    @Test("旧版本布局文件会被迁移")
    func migratesLegacyFile() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let legacy = """
        {"version":1,"orderedPaths":["/a.app","/b.app"]}
        """
        try Data(legacy.utf8).write(to: url)

        let loaded = LayoutStore(fileURL: url).load()
        #expect(loaded.pages.count == 1)
        #expect(loaded.pages[0].items.map(\.appPaths) == [["/a.app"], ["/b.app"]])
    }

    @Test("导出后再导入能还原")
    func exportImport() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let store = LayoutStore(fileURL: url)
        let layout = Layout(pages: [LayoutPage(items: [.app(path: "/a.app")])])
        store.save(layout)

        let data = try store.exportData(layout)
        let restored = try store.importData(data)
        #expect(restored.pages.count == 1)
        #expect(restored.pages[0].items.map(\.appPaths) == [["/a.app"]])
    }

    /// 文件损坏时返回空布局，但原文件要挪到旁边留底：否则下一次保存就把用户的手工布局覆盖了。
    @Test("文件损坏时返回空布局并保留原文件")
    func corruptFile() throws {
        let url = tempURL()
        let garbage = Data("不是 JSON".utf8)
        try garbage.write(to: url)
        // 留底文件名形如 layout-<UUID>.corrupt-<时间戳>.json，按自己的 UUID 前缀找
        let prefix = url.deletingPathExtension().lastPathComponent
        let directory = url.deletingLastPathComponent()
        func keptCopies() -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.lastPathComponent.contains(".corrupt-") }
        }
        defer {
            for file in [url] + keptCopies() { try? FileManager.default.removeItem(at: file) }
        }

        let store = LayoutStore(fileURL: url)
        #expect(store.load().pages.isEmpty)

        // 原文件已改名挪到同目录，内容原样保留
        let kept = keptCopies()
        let keptData = try kept.first.map { try Data(contentsOf: $0) }
        #expect(kept.count == 1)
        #expect(keptData == garbage)
        #expect(!FileManager.default.fileExists(atPath: url.path))

        // 之后正常保存不会动留底
        store.save(Layout(pages: [LayoutPage(items: [.app(path: "/fresh.app")])]))
        #expect(store.load().pages.first?.items == [.app(path: "/fresh.app")])
        #expect(kept.first.map { FileManager.default.fileExists(atPath: $0.path) } == true)
    }

    /// 库文件不存在 = 全新开始，不算损坏，也不该生成留底文件。
    @Test("布局文件不存在时返回空布局且不产生留底")
    func missingFile() {
        let url = tempURL()
        let prefix = url.deletingPathExtension().lastPathComponent
        let store = LayoutStore(fileURL: url)
        #expect(store.load().pages.isEmpty)
        let siblings = ((try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(),
                                                                      includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
        #expect(siblings.isEmpty)
    }

    /// 异步读盘与同步读盘读到同一份内容。
    @Test("异步加载与同步加载一致")
    func asyncLoadMatchesSyncLoad() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let store = LayoutStore(fileURL: url)
        store.save(Layout(pages: [LayoutPage(items: [.app(path: "/async.app")])]))
        let loaded = await store.loadAsync()
        #expect(loaded.pages.first?.items == [.app(path: "/async.app")])
    }

    @Test("后台保存后 load 能读到最新内容")
    func backgroundSaveIsVisibleToLoad() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let store = LayoutStore(fileURL: url)
        let layout = Layout(pages: [LayoutPage(items: [.app(path: "/c.app")])])
        store.saveInBackground(layout)

        #expect(store.load().pages.first?.items == [.app(path: "/c.app")])
    }
}
