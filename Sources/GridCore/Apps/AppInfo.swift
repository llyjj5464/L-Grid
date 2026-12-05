// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// 已安装应用。
struct AppInfo: Identifiable, Hashable {
    /// 用路径做稳定 ID。
    var id: String { path }
    let name: String
    let path: String
    let bundleId: String?
    /// 应用包的修改时间（秒）。图标缓存用它做失效判断，避免主线程读磁盘。
    let revision: Double

    init(name: String, path: String, bundleId: String? = nil, revision: Double = 0) {
        self.name = name
        self.path = path
        self.bundleId = bundleId
        self.revision = revision
    }
}
