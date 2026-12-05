// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// 全屏覆盖面板：无边框、可成为 key window、层级压过菜单栏。
final class GridPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Esc 关闭（输入框的 Esc 在 SwiftUI 层处理，这里兜底）。
    ///
    /// 必须回到 `PanelController.hide()`，不能在这里直接 orderOut：那会绕过 hide() 里的
    /// monitor 清理，残留的 local monitor 会继续吞方向键和滚轮。
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

extension Notification.Name {
    static let gridPanelDidHide = Notification.Name("gridPanelDidHide")
    /// 面板真正拿到键盘焦点之后发出，用来重置搜索框焦点。
    static let gridPanelDidShow = Notification.Name("gridPanelDidShow")
    /// 从面板里请求打开设置窗口。
    static let gridOpenSettings = Notification.Name("gridOpenSettings")
}
