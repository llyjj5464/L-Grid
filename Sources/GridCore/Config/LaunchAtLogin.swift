// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import ServiceManagement

/// 开机自启动：把主 app 注册成登录项（macOS 13+ SMAppService）。
///
/// 未签名 / 未公证的构建可能注册失败，或进入「需要批准」状态；
/// 失败原因交给设置页显示，不在这里吞掉。
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// 给设置页显示的状态，覆盖「已注册但等待系统批准」这种情况。
    static var statusText: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "已开启"
        case .requiresApproval: return "等待系统批准（系统设置 → 通用 → 登录项）"
        case .notRegistered: return "未开启"
        case .notFound: return "系统未找到该应用"
        @unknown default: return "未知状态"
        }
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
