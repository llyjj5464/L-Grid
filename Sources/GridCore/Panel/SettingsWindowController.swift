// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// 设置窗口。用普通 NSWindow 承载 SwiftUI 视图：
/// SwiftUI 的 Settings 场景会在 app 激活时自动弹窗，不适合这种「后台面板型」app。
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 700),
            // 设置窗口按 HIG 置灰最小化按钮：⌘, 呼出很快，不需要留在 Dock。
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "L-Grid 设置"
        window.contentView = NSHostingView(rootView: SettingsScene())
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
