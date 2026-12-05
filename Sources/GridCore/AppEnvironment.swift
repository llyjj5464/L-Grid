// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SwiftUI

/// 全局共享对象：AppDelegate 与设置页都要用同一份视图模型。
@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    let settings: AppSettings
    let viewModel: GridViewModel

    init(settings: AppSettings = .shared) {
        self.settings = settings
        viewModel = GridViewModel(settings: settings)
    }
}

/// 设置场景入口。App 目标只引用这一个 public 视图，其余实现留在库里。
public struct SettingsScene: View {
    public init() {}

    public var body: some View {
        SettingsView(settings: AppEnvironment.shared.settings,
                     viewModel: AppEnvironment.shared.viewModel)
    }
}
