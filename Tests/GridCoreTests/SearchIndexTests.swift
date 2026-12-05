// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import GridCore

@Suite("搜索索引")
struct SearchIndexTests {
    private func app(_ name: String, bundleId: String? = nil) -> AppInfo {
        AppInfo(name: name, path: "/Applications/\(name).app", bundleId: bundleId)
    }

    @Test("缩写能命中：vsc → Visual Studio Code")
    func abbreviationMatches() {
        let entries = SearchIndex.build(from: [
            app("Visual Studio Code"),
            app("Safari"),
        ])
        let results = SearchIndex.filter(entries, query: "vsc")
        #expect(results.map(\.name) == ["Visual Studio Code"])
    }

    @Test("驼峰缩写能命中：VS Code → vsc")
    func camelCaseMatches() {
        let entries = SearchIndex.build(from: [app("VS Code")])
        let results = SearchIndex.filter(entries, query: "vsc")
        #expect(results.map(\.name) == ["VS Code"])
    }

    @Test("中文拼音首字母能命中：wx → 微信")
    func pinyinInitialsMatch() {
        let entries = SearchIndex.build(from: [app("微信"), app("钉钉")])
        let results = SearchIndex.filter(entries, query: "wx")
        #expect(results.map(\.name) == ["微信"])
    }

    @Test("中文全拼能命中：weixin → 微信")
    func pinyinFullMatches() {
        let entries = SearchIndex.build(from: [app("微信"), app("网易云音乐")])
        let results = SearchIndex.filter(entries, query: "weixin")
        #expect(results.map(\.name) == ["微信"])
    }

    @Test("原始名称优先于缩写")
    func rawNameRanksFirst() {
        let entries = SearchIndex.build(from: [app("Safari"), app("Safari Tamer")])
        let results = SearchIndex.filter(entries, query: "safari")
        #expect(results.first?.name == "Safari")
    }

    @Test("空查询返回全部")
    func emptyQueryReturnsAll() {
        let entries = SearchIndex.build(from: [app("A"), app("B")])
        #expect(SearchIndex.filter(entries, query: "  ").count == 2)
    }

    @Test("不匹配时返回空")
    func noMatch() {
        let entries = SearchIndex.build(from: [app("Safari")])
        #expect(SearchIndex.filter(entries, query: "zzzz").isEmpty)
    }
}
