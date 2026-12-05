// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// 文件夹：网格上的一个聚合格子，内部是一组 app。
struct Folder: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    /// 用户自定义标题；为空时用首个 app 名兜底。
    var title: String = ""
    /// 成员 app 路径，保持顺序。
    var appPaths: [String] = []

    var isEmpty: Bool { appPaths.isEmpty }
}

/// 布局项：单个 app，或一个文件夹。
enum LayoutItem: Codable, Hashable, Identifiable {
    case app(path: String)
    case folder(Folder)

    var id: String {
        switch self {
        case .app(let path): return "app:\(path)"
        case .folder(let folder): return "folder:\(folder.id.uuidString)"
        }
    }

    /// 该布局项引用的所有 app 路径（文件夹展开为成员）。
    var appPaths: [String] {
        switch self {
        case .app(let path): return [path]
        case .folder(let folder): return folder.appPaths
        }
    }
}

/// 布局中的一页。
struct LayoutPage: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var items: [LayoutItem] = []
}

/// 完整布局。变更立即落盘（红线）。
struct Layout: Codable, Hashable {
    static let currentVersion = 2

    var version: Int = Layout.currentVersion
    /// 页序列，顺序即翻页顺序。
    var pages: [LayoutPage] = []
    /// 被隐藏的 app 路径，不出现在网格里。
    var hiddenPaths: [String] = []
    /// v1 遗留字段：早期版本只有一份扁平顺序表，读取时迁移成单页。
    var orderedPaths: [String] = []

    init(version: Int = Layout.currentVersion,
         pages: [LayoutPage] = [],
         hiddenPaths: [String] = [],
         orderedPaths: [String] = []) {
        self.version = version
        self.pages = pages
        self.hiddenPaths = hiddenPaths
        self.orderedPaths = orderedPaths
    }

    /// 网格中出现的全部布局项，按页顺序展开。
    var allItems: [LayoutItem] {
        pages.flatMap(\.items)
    }

    /// 是否存在指定的 app（含文件夹成员）。
    func contains(path: String) -> Bool {
        allItems.contains { $0.appPaths.contains(path) }
    }

    /// 找到 app 所在的位置：直接格子返回 nil，文件夹成员返回所属文件夹。
    func folder(containing path: String) -> Folder? {
        for item in allItems {
            if case .folder(let folder) = item, folder.appPaths.contains(path) {
                return folder
            }
        }
        return nil
    }
}

// MARK: - 编解码

extension Layout {
    private enum CodingKeys: String, CodingKey {
        case version, pages, hiddenPaths, orderedPaths
    }

    /// 手工实现以兼容 v1 布局文件：老文件只有 orderedPaths，缺字段走默认值。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        pages = try c.decodeIfPresent([LayoutPage].self, forKey: .pages) ?? []
        hiddenPaths = try c.decodeIfPresent([String].self, forKey: .hiddenPaths) ?? []
        orderedPaths = try c.decodeIfPresent([String].self, forKey: .orderedPaths) ?? []
    }
}
