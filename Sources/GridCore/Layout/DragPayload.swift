// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// 拖拽中的数据：一个 app，或整个文件夹。
enum DragPayload: Codable, Equatable {
    case app(path: String, page: Int, index: Int)
    case folder(id: UUID, page: Int, index: Int)

    var appPath: String? {
        if case .app(let path, _, _) = self { return path }
        return nil
    }

    var folderID: UUID? {
        if case .folder(let id, _, _) = self { return id }
        return nil
    }

    /// 拖拽源在页面里的位置。
    var sourceLocation: (page: Int, index: Int) {
        switch self {
        case .app(_, let page, let index), .folder(_, let page, let index):
            return (page, index)
        }
    }
}

/// 落点意图。由落点位置与命中区域决定。
enum DropIntent: Equatable {
    /// 插到目标格子的前面。
    case insertBefore(page: Int, index: Int)
    /// 插到目标格子的后面。
    case insertAfter(page: Int, index: Int)
    /// 落在格子中央：与目标 app 建文件夹，或加入目标文件夹。
    case merge(page: Int, index: Int)

    var page: Int {
        switch self {
        case .insertBefore(let page, _), .insertAfter(let page, _), .merge(let page, _):
            return page
        }
    }

    var index: Int {
        switch self {
        case .insertBefore(_, let index), .insertAfter(_, let index), .merge(_, let index):
            return index
        }
    }
}
