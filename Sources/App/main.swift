// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import GridCore

// 纯 AppKit 入口：主界面是手写的全屏 NSPanel，用 SwiftUI 的 App 生命周期会让
// Settings 场景在启动时自动弹窗，这里改用标准 NSApplication 启动流程。
setvbuf(stdout, nil, _IONBF, 0)

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
