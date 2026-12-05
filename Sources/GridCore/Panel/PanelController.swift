// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// 负责创建/显示/隐藏全屏面板。网格视图常驻复用，呼出只播动画不重建（规避 Launchie 的坑）。
@MainActor
final class PanelController {
    /// 面板内关闭手势的 magnify 累计阈值（magnify 事件单位）。
    nonisolated static let pinchThreshold: Double = 0.12

    /// 两次 magnify 事件间隔超过该秒数视为「新手势」，重新累计。
    nonisolated static let pinchGestureTimeout: Double = 0.25

    private let viewModel: GridViewModel
    private let settings: AppSettings
    private var panel: GridPanel?
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var magnifyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var scrollAccumulator: CGFloat = 0
    /// 本次滚轮/滑动手势锁定的主轴（横向双指滑动或纵向滚轮）。
    private var scrollAxis: ScrollAxis?
    /// 触控板纵向一次滑动手势只翻一页（防惯性连翻）；鼠标滚轮无 phase，不用此锁。
    private var scrollFired = false
    /// 横向跟手滑动的速度估计（点/秒），手势结束时交给沉降逻辑。
    private var panVelocity: CGFloat = 0
    private var lastPanTimestamp: TimeInterval = 0
    private var pinchAccumulator: Double = 0
    private var lastPinchTimestamp: TimeInterval = 0
    /// 淡出的世代号：淡出进行中再次呼出时，旧回调作废（否则会把刚打开的面板关掉并清空搜索词）。
    private var hideGeneration = 0

    init(viewModel: GridViewModel, settings: AppSettings = .shared) {
        self.viewModel = viewModel
        self.settings = settings
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    /// 启动时预建面板与 SwiftUI 视图：首次呼出不再卡在 NSHostingView 的创建/布局上。
    func prepare() {
        guard panel == nil else { return }
        let panel = makePanel()
        if let screen = activeScreen() {
            panel.setFrame(screen.frame, display: false)
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        self.panel = panel
        viewModel.prefetchIcons()
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        print("[panel] show() called, isVisible=\(panel.isVisible)")

        // 作废还在路上的旧淡出回调
        hideGeneration += 1
        // 打开时不带任何 hover 残留框
        GridCellView.clearHover()

        guard let screen = activeScreen() else { return }
        // 覆盖整屏含菜单栏区域（规避"全屏不遮菜单栏"的坑）。
        if panel.frame != screen.frame {
            panel.setFrame(screen.frame, display: true)
        }
        applyWindowLevel()

        // 从终端直接启动时 app 处于隐藏状态，activate 之前要先 unhide。
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
        animateIn()
        installMonitors()
        viewModel.prefetchIcons()
        // 激活是异步的，下一轮 run loop 再抢 key，搜索框才能拿到键盘输入。
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.panel else { return }
            panel.makeKey()
            NotificationCenter.default.post(name: .gridPanelDidShow, object: nil)
        }
    }

    func hide() {
        guard let panel else { return }
        print("[panel] hide() called")
        removeMonitors()
        GridCellView.clearHover()
        hideGeneration += 1
        let generation = hideGeneration
        animateOut { [weak self] in
            guard let self, generation == self.hideGeneration else { return }
            panel.orderOut(nil)
            self.viewModel.clearSearch()
            NotificationCenter.default.post(name: .gridPanelDidHide, object: nil)
        }
    }

    /// 面板 keyDown 里的 Esc 兜底：输入框已经接住的 Esc 不会走到这里，
    /// 真走到了就按正常关闭处理（而不是只 orderOut）。正在淡出时忽略。
    private func escapeFallback() {
        guard isVisible else { return }
        hide()
    }

    // MARK: - 动画

    /// 淡入。只做容器层透明度，不做缩放：对整屏毛玻璃做 `transform.scale`
    /// 会让系统每帧重算背景模糊，直接卡成幻灯片。
    /// 系统「减弱动态效果」开启时不加过渡，直接显示。
    private func animateIn() {
        guard let panel, let host = panel.contentView else { return }
        host.wantsLayer = true

        panel.alphaValue = 1
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            host.layer?.opacity = 1
            return
        }
        host.layer?.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.16
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        host.layer?.add(fade, forKey: "grid.fade")
        // 模型值直接落到最终状态，动画只负责视觉过渡，动画没跑也不会看不见面板。
        host.layer?.opacity = 1
    }

    /// 淡出，结束后回调。减弱动态效果时直接回调，不做透明度过渡。
    private func animateOut(completion: @escaping () -> Void) {
        guard let panel, let host = panel.contentView else {
            completion()
            return
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            completion()
            return
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.16
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        host.layer?.add(fade, forKey: "grid.fade")
        host.layer?.opacity = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: completion)
    }

    // MARK: - 窗口层级

    /// 覆盖菜单栏时层级要压过菜单栏；系统不允许只盖菜单栏而保留程序坞，
    /// 所以这一档同时也会盖住程序坞（设置页有说明）。
    private func applyWindowLevel() {
        guard let panel else { return }
        if settings.coverMenuBar {
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        } else {
            panel.level = NSWindow.Level(rawValue: 19) // 程序坞(20)与菜单栏(24)之下
        }
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }

    // MARK: - 输入

    private func installMonitors() {
        removeMonitors()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event) ? nil : event
        }

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            return self.handleScroll(event) ? nil : event
        }

        // 面板打开时全局监听收不到自己的事件，必须用 local monitor 才能「捏合关闭」。
        magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handlePinchToClose(event)
            }
            return event
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isVisible, let screen = self.activeScreen() else { return }
                self.panel?.setFrame(screen.frame, display: true)
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        if let magnifyMonitor { NSEvent.removeMonitor(magnifyMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        keyMonitor = nil
        scrollMonitor = nil
        magnifyMonitor = nil
        screenObserver = nil
        resetScrollGesture()
        pinchAccumulator = 0
    }

    /// 翻页快捷键。搜索时有输入框焦点，方向键让给文本框。
    private func handleKey(_ event: NSEvent) -> Bool {
        guard viewModel.effectiveQuery.isEmpty else { return false }
        switch event.keyCode {
        case 123: // ←
            viewModel.previousPage()
            return true
        case 124: // →
            viewModel.nextPage()
            return true
        case 116: // PageUp
            viewModel.previousPage()
            return true
        case 121: // PageDown
            viewModel.nextPage()
            return true
        case 115: // Home
            viewModel.goToPage(0)
            return true
        case 119: // End
            viewModel.goToPage(viewModel.pageCount - 1)
            return true
        default:
            return false
        }
    }

    /// 面板打开时的捏合关闭：与全局手势同一阈值，累计到达后关闭一次。
    private func handlePinchToClose(_ event: NSEvent) {
        if event.timestamp - lastPinchTimestamp > PanelController.pinchGestureTimeout {
            pinchAccumulator = 0
        }
        lastPinchTimestamp = event.timestamp
        pinchAccumulator += abs(Double(event.magnification))
        guard pinchAccumulator >= PanelController.pinchThreshold else { return }
        pinchAccumulator = 0
        hide()
    }

    /// 翻页手势的主轴。
    private enum ScrollAxis {
        case horizontal, vertical
    }

    private func resetScrollGesture() {
        scrollAccumulator = 0
        scrollAxis = nil
        scrollFired = false
        panVelocity = 0
        lastPanTimestamp = 0
    }

    /// 滚轮 / 双指滑动翻页。
    ///
    /// - 触控板双指**横向**滑动：跟手翻页——deltaX 实时驱动页面偏移，松手后按
    ///   偏移量与速度弹簧沉降（Launchpad 手感：自然滚动下左滑 = 下一页）；
    /// - 触控板纵向 / 鼠标滚轮：累计阈值翻页，避免一格一格翻（规避 AppGrid 体验）；
    /// - 惯性阶段（momentum）不参与，防止一次滑动手势连翻多页。
    private func handleScroll(_ event: NSEvent) -> Bool {
        guard viewModel.effectiveQuery.isEmpty else { return false }
        // 手指抬起后的惯性事件不处理（鼠标滚轮 momentumPhase 恒为空，不受影响）。
        guard event.momentumPhase.isEmpty else { return false }

        let isTrackpadGesture = !event.phase.isEmpty
        if event.phase == .began {
            resetScrollGesture()
            lastPanTimestamp = event.timestamp
        }
        if event.phase == .ended || event.phase == .cancelled {
            if scrollAxis == .horizontal {
                viewModel.endPagePan(velocity: panVelocity)
            }
            resetScrollGesture()
            return false
        }

        // 主轴锁定：按手势第一个有效事件判定横/纵，之后不再变。
        if scrollAxis == nil {
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            guard abs(dx) > 0.1 || abs(dy) > 0.1 else { return false }
            scrollAxis = abs(dx) > abs(dy) ? .horizontal : .vertical
        }

        // 触控板横向滑动：跟手驱动页面偏移，并估计滑动速度供沉降判断。
        if scrollAxis == .horizontal, isTrackpadGesture {
            let dt = event.timestamp - lastPanTimestamp
            if dt > 0 {
                let instant = event.scrollingDeltaX / CGFloat(dt)
                panVelocity = panVelocity * 0.7 + instant * 0.3
            }
            lastPanTimestamp = event.timestamp
            viewModel.updatePagePan(by: event.scrollingDeltaX)
            return true
        }

        // 纵向路径：累计阈值翻页；触控板一次手势只翻一页，鼠标滚轮可连续翻。
        if isTrackpadGesture, scrollFired { return true }
        scrollAccumulator += event.scrollingDeltaY
        let threshold: CGFloat = 30
        guard abs(scrollAccumulator) > threshold else { return false }
        let forward = scrollAccumulator > 0
        if isTrackpadGesture {
            scrollFired = true
        } else {
            scrollAccumulator = 0
        }
        if forward {
            viewModel.nextPage()
        } else {
            viewModel.previousPage()
        }
        return true
    }

    // MARK: - 面板

    private func makePanel() -> GridPanel {
        let panel = GridPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // 压过菜单栏；可加入所有 Space 与全屏 Space。
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Esc 兜底走完整的 hide()，monitor 才会被拆掉
        panel.onEscape = { [weak self] in self?.escapeFallback() }

        let root = GridRootView(viewModel: viewModel, settings: settings) { [weak self] in
            self?.hide()
        }
        panel.contentView = NSHostingView(rootView: root)
        return panel
    }
}
