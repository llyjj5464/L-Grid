// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import GridCore

/// 扫描结果与布局对齐的纯函数部分（`GridViewModel.alignedLayout`）。
@Suite("扫描结果对齐布局")
@MainActor
struct GridViewModelTests {
    private func app(_ name: String) -> AppInfo {
        AppInfo(name: name, path: "/Applications/\(name).app")
    }

    /// 扫描要几百毫秒。这期间用户可能已经拖拽过：对齐必须以当前布局为准，
    /// 不能用扫描前读到的旧快照把拖拽结果顶掉。
    @Test("扫描期间的手工调整不会被旧快照顶掉")
    func keepsEditsMadeDuringScan() {
        let base = Layout(pages: [LayoutPage(items: [.app(path: "/Applications/B.app"),
                                                       .app(path: "/Applications/A.app"),
                                                       .app(path: "/gone.app")])])
        let scanned = [app("A"), app("B"), app("New")]
        let result = GridViewModel.alignedLayout(base: base, scanned: scanned, capacity: 35, repack: false)

        // 用户拖出来的顺序 B、A 保留；已卸载的剔除；新装的追加到末尾
        #expect(result.layout.allItems.map(\.appPaths) == [["/Applications/B.app"], ["/Applications/A.app"], ["/Applications/New.app"]])
        #expect(result.visible.map(\.name) == ["A", "B", "New"])
        #expect(result.hidden.isEmpty)
    }

    @Test("按当前布局的隐藏名单拆分可见与隐藏")
    func splitsHiddenApps() {
        let base = Layout(pages: [LayoutPage(items: [.app(path: "/Applications/A.app")])],
                          hiddenPaths: ["/Applications/B.app"])
        let result = GridViewModel.alignedLayout(base: base, scanned: [app("A"), app("B")], capacity: 35, repack: false)
        #expect(result.visible.map(\.name) == ["A"])
        #expect(result.hidden.map(\.name) == ["B"])
        #expect(result.layout.hiddenPaths == ["/Applications/B.app"])
    }

    @Test("新装的 app 把末页撑爆时溢出到新页")
    func overflowsLastPage() {
        let base = Layout(pages: [LayoutPage(items: [.app(path: "/Applications/A.app")])])
        let scanned = [app("A")] + (0..<4).map { app("New\($0)") }
        let result = GridViewModel.alignedLayout(base: base, scanned: scanned, capacity: 2, repack: false)
        // 5 个 app、每页 2 个 → 3 页，每页都不超容量
        #expect(result.layout.pages.map { $0.items.count } == [2, 2, 1])
        #expect(result.layout.allItems.count == 5)
    }

    @Test("旧布局一页超过当前网格容量时整页重排")
    func repacksWhenPageOverflows() {
        let base = Layout(pages: [LayoutPage(items: (0..<5).map { .app(path: "/Applications/O\($0).app") })])
        let scanned = (0..<5).map { app("O\($0)") }
        let result = GridViewModel.alignedLayout(base: base, scanned: scanned, capacity: 2, repack: false)
        #expect(result.layout.pages.map { $0.items.count } == [2, 2, 1])
    }
}
