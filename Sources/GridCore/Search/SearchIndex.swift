// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// 搜索索引：为每个 app 预生成匹配 token 并打分。
///
/// 竞品通病是搜不到缩写，这里同时覆盖：
/// - 全名与去空格变体（"Visual Studio Code" → "visualstudiocode"）
/// - 词首缩写（"Visual Studio Code" → "vsc"）
/// - 全大写驼峰缩写（"VS Code" → "vsc"）
/// - 中文全拼与拼音首字母（"微信" → "weixin" / "wx"）
enum SearchIndex {
    struct Entry {
        let app: AppInfo
        let tokens: [Token]
    }

    struct Token {
        let text: String
        /// 权重越小越优先（原始名称最高）。
        let weight: Int
    }

    private enum Weight {
        static let rawName = 0
        static let compactName = 1
        static let uppercaseInitials = 2
        static let wordInitials = 3
        static let pinyinFull = 4
        static let pinyinInitials = 5
        static let pinyinSyllables = 6
        static let bundleId = 7
    }

    static func build(from apps: [AppInfo]) -> [Entry] {
        apps.map { app in
            var tokens: [String: Int] = [:]

            func add(_ text: String, weight: Int) {
                guard !text.isEmpty else { return }
                if let existing = tokens[text], existing <= weight { return }
                tokens[text] = weight
            }

            let name = app.name
            let lower = name.lowercased()
            add(lower, weight: Weight.rawName)
            add(lower.replacingOccurrences(of: " ", with: ""), weight: Weight.compactName)
            add(Pinyin.uppercaseInitials(of: name), weight: Weight.uppercaseInitials)
            add(Pinyin.initials(of: name), weight: Weight.wordInitials)

            let pinyin = Pinyin.transliterate(name)
            add(pinyin.full, weight: Weight.pinyinFull)
            let pinyinInitials = pinyin.syllables.compactMap { syllable -> Character? in syllable.first }.map(String.init).joined()
            add(pinyinInitials, weight: Weight.pinyinInitials)
            add(pinyin.syllables.joined(separator: " "), weight: Weight.pinyinSyllables)

            if let bundleId = app.bundleId?.lowercased() {
                add(bundleId, weight: Weight.bundleId)
            }

            return Entry(app: app, tokens: tokens.map { Token(text: $0.key, weight: $0.value) })
        }
    }

    /// 按查询词过滤并排序。原始名称前缀权重最高，缩写/拼音次之。
    static func filter(_ entries: [Entry], query: String) -> [AppInfo] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return entries.map(\.app) }

        var scored: [(app: AppInfo, score: Int)] = []
        for entry in entries {
            var best = Int.max
            for token in entry.tokens {
                guard token.text.contains(q) else { continue }
                let kind: Int
                if token.text == q {
                    kind = 0
                } else if token.text.hasPrefix(q) {
                    kind = 1
                } else {
                    kind = 2
                }
                best = min(best, token.weight * 10 + kind)
            }
            if best != Int.max {
                scored.append((entry.app, best))
            }
        }
        return scored
            .sorted {
                $0.score != $1.score
                    ? $0.score < $1.score
                    : $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending
            }
            .map(\.app)
    }
}
