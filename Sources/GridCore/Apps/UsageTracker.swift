// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// 记录应用的启动时间与次数，用于「最近使用 / 使用频率」排序。
@MainActor
final class UsageTracker {
    static let shared = UsageTracker()

    private enum Key {
        static let lastUsed = "usage.lastUsed"
        static let counts = "usage.counts"
    }

    private let defaults: UserDefaults
    private var lastUsedCache: [String: Double]
    private var countsCache: [String: Int]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastUsedCache = defaults.dictionary(forKey: Key.lastUsed) as? [String: Double] ?? [:]
        countsCache = defaults.dictionary(forKey: Key.counts) as? [String: Int] ?? [:]
    }

    /// 记录一次启动。
    func record(_ path: String) {
        lastUsedCache[path] = Date().timeIntervalSince1970
        countsCache[path, default: 0] += 1
        defaults.set(lastUsedCache, forKey: Key.lastUsed)
        defaults.set(countsCache, forKey: Key.counts)
    }

    func lastUsed(_ path: String) -> Double {
        lastUsedCache[path] ?? 0
    }

    func count(_ path: String) -> Int {
        countsCache[path] ?? 0
    }

    /// 按指定方式排序。手动排序不走这里。
    func sorted(_ apps: [AppInfo], by mode: AppSortMode) -> [AppInfo] {
        switch mode {
        case .manual:
            return apps
        case .recent:
            return apps.sorted { lhs, rhs in
                let l = lastUsed(lhs.path), r = lastUsed(rhs.path)
                if l != r { return l > r }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        case .frequent:
            return apps.sorted { lhs, rhs in
                let l = count(lhs.path), r = count(rhs.path)
                if l != r { return l > r }
                let lu = lastUsed(lhs.path), ru = lastUsed(rhs.path)
                if lu != ru { return lu > ru }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }
}
