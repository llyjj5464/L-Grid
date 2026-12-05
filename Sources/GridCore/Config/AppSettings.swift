// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import AppKit
import Combine

/// 网格排序方式。
enum AppSortMode: String, CaseIterable, Identifiable {
    /// 按用户拖拽的布局顺序。
    case manual
    /// 按最近启动时间。
    case recent
    /// 按启动次数。
    case frequent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: return "手动排序"
        case .recent: return "最近使用"
        case .frequent: return "使用频率"
        }
    }
}

/// 全局设置。写入 UserDefaults，改动立即生效。
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private enum Key {
        static let searchDebounceMs = "searchDebounceMs"
        static let gridColumns = "gridColumns"
        static let gridRows = "gridRows"
        static let sortMode = "sortMode"
        static let coverMenuBar = "coverMenuBar"
        static let closeOnLaunch = "closeOnLaunch"
        static let hotkeyEnabled = "hotkeyEnabled"
        static let hotkeyKeyCode = "hotkeyKeyCode"
        static let hotkeyModifiers = "hotkeyModifiers"
        static let hotkeyDisplay = "hotkeyDisplay"
    }

    /// 搜索防抖毫秒数。红线：默认 ≤150ms 且可配置。
    @Published var searchDebounceMs: Int {
        didSet { defaults.set(searchDebounceMs, forKey: Key.searchDebounceMs) }
    }

    /// 网格列数。页容量 = 列 × 行。
    @Published var gridColumns: Int {
        didSet { defaults.set(gridColumns, forKey: Key.gridColumns) }
    }

    /// 网格行数。与列数一起决定页容量，图标大小按可用空间自动缩放。
    @Published var gridRows: Int {
        didSet { defaults.set(gridRows, forKey: Key.gridRows) }
    }

    /// 排序方式。
    @Published var sortMode: AppSortMode {
        didSet { defaults.set(sortMode.rawValue, forKey: Key.sortMode) }
    }

    /// 是否全屏覆盖菜单栏（连带覆盖程序坞，见设置页说明）。
    @Published var coverMenuBar: Bool {
        didSet { defaults.set(coverMenuBar, forKey: Key.coverMenuBar) }
    }

    /// 启动应用后是否自动关闭面板。
    @Published var closeOnLaunch: Bool {
        didSet { defaults.set(closeOnLaunch, forKey: Key.closeOnLaunch) }
    }

    /// 全局快捷键呼出面板。默认关闭；键值用 NSEvent 的 keyCode + ModifierFlags rawValue 存。
    @Published var hotkeyEnabled: Bool {
        didSet { defaults.set(hotkeyEnabled, forKey: Key.hotkeyEnabled) }
    }
    @Published var hotkeyKeyCode: Int {
        didSet { defaults.set(hotkeyKeyCode, forKey: Key.hotkeyKeyCode) }
    }
    /// NSEvent.ModifierFlags 的 rawValue 组合（command/shift/option/control 之一或多个）。
    @Published var hotkeyModifiers: Int {
        didSet { defaults.set(hotkeyModifiers, forKey: Key.hotkeyModifiers) }
    }
    /// 仅用于设置页显示的组合键文案（如 "⌥ Space"），随录制一起写入。
    @Published var hotkeyDisplay: String {
        didSet { defaults.set(hotkeyDisplay, forKey: Key.hotkeyDisplay) }
    }

    private let defaults: UserDefaults

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        Self.migrateLegacyDefaults(into: defaults)
        searchDebounceMs = defaults.object(forKey: Key.searchDebounceMs) as? Int ?? 120
        gridColumns = defaults.object(forKey: Key.gridColumns) as? Int ?? 7
        gridRows = defaults.object(forKey: Key.gridRows) as? Int ?? 5
        sortMode = AppSortMode(rawValue: defaults.string(forKey: Key.sortMode) ?? "") ?? .manual
        coverMenuBar = defaults.object(forKey: Key.coverMenuBar) as? Bool ?? true
        closeOnLaunch = defaults.object(forKey: Key.closeOnLaunch) as? Bool ?? true
        hotkeyEnabled = defaults.object(forKey: Key.hotkeyEnabled) as? Bool ?? false
        hotkeyKeyCode = defaults.object(forKey: Key.hotkeyKeyCode) as? Int ?? 49 // Space
        hotkeyModifiers = defaults.object(forKey: Key.hotkeyModifiers)
            as? Int ?? Int(NSEvent.ModifierFlags.option.rawValue) // ⌥
        hotkeyDisplay = defaults.object(forKey: Key.hotkeyDisplay) as? String ?? "⌥ Space"
    }

    /// 从 L-Launchpad 时代的 bundle id 迁移已有设置，避免改名后偏好归零。
    private static func migrateLegacyDefaults(into defaults: UserDefaults) {
        guard let legacy = UserDefaults(suiteName: "dev.llaunchpad.app") else { return }
        let keys = [
            Key.searchDebounceMs, Key.gridColumns, Key.gridRows,
            Key.sortMode, Key.coverMenuBar, Key.closeOnLaunch,
        ]
        for key in keys where defaults.object(forKey: key) == nil {
            if let value = legacy.object(forKey: key) {
                defaults.set(value, forKey: key)
            }
        }
    }
}
