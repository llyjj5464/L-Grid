// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let environment = AppEnvironment.shared
    private var panelController: PanelController?
    private var libraryMonitor: AppLibraryMonitor?
    private var settingsController: SettingsWindowController?
    private var hotKeyManager: HotKeyManager?
    private var cancellables: Set<AnyCancellable> = []

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // 普通 App：保留 Dock 图标，用户可把图标拖到 Dock 原火箭位。
        NSApp.setActivationPolicy(.regular)
        installMainMenu()

        let controller = PanelController(viewModel: environment.viewModel, settings: environment.settings)
        panelController = controller
        // 预建面板：首次呼出不卡在 NSHostingView 创建上。
        controller.prepare()
        settingsController = SettingsWindowController()

        // 面板里的「设置」按钮 → 打开设置窗口（先收起全屏面板，否则会被压在面板后面）。
        NotificationCenter.default.publisher(for: .gridOpenSettings)
            .sink { [weak self] _ in self?.showSettings() }
            .store(in: &cancellables)

        // 全局快捷键呼出（默认关闭，设置页开启）。Carbon 注册制，无需权限。
        let hotkeys = HotKeyManager { [weak controller] in
            Task { @MainActor in controller?.toggle() }
        }
        hotKeyManager = hotkeys
        let applyHotKey = { [weak self] in
            self?.hotKeyManager?.apply(
                enabled: self?.environment.settings.hotkeyEnabled ?? false,
                keyCode: self?.environment.settings.hotkeyKeyCode ?? 49,
                modifiers: self?.environment.settings.hotkeyModifiers ?? 0
            )
        }
        applyHotKey()
        environment.settings.$hotkeyEnabled
            .combineLatest(environment.settings.$hotkeyKeyCode, environment.settings.$hotkeyModifiers)
            .dropFirst()
            .sink { [applyHotKey] _ in applyHotKey() }
            .store(in: &cancellables)

        // 应用安装/卸载时实时同步索引与布局。
        libraryMonitor = AppLibraryMonitor { [weak self] in
            self?.environment.viewModel.reload()
        }

        // 后台扫描应用，不阻塞启动（红线：主线程零磁盘 IO）。
        environment.viewModel.reload()

        // 双击启动（首次打开）直接弹出面板，而不是只在 Dock 出现图标。
        // 已经在运行时再点 Dock 图标走 applicationShouldHandleReopen。
        controller.show()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 主界面是常驻后台的全屏面板，关掉设置窗口不能让 app 退出。
        false
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 点 Dock 图标 = 呼出面板。
        panelController?.toggle()
        return false
    }

    // MARK: - 菜单

    /// 手动装主菜单：SwiftUI App 生命周期不可用时（纯 AppKit 入口）需要自己来。
    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 L-Grid",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = appMenu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 L-Grid",
                        action: #selector(NSApplication.hide(_:)),
                        keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 L-Grid",
                        action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 编辑菜单：搜索框需要 ⌘C / ⌘V / ⌘A。
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.helpMenu = nil
    }

    @objc private func showSettings() {
        panelController?.hide()
        settingsController?.show()
    }
}
