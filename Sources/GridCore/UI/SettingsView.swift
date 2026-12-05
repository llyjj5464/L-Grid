// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// 设置页的临时状态。当前工具链缺少 SwiftUI 宏插件，用 @StateObject 承载状态。
@MainActor
final class SettingsState: ObservableObject {
    @Published var message: String?
    @Published var launchMessage: String?
    @Published var isBusy = false
    @Published var isRecordingHotkey = false
    private var hotkeyMonitor: Any?

    /// 进入录制状态：在 app 内监听下一次 keyDown，捕获快捷键组合。
    func startRecording(settings: AppSettings) {
        isRecordingHotkey = true
        hotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecordingHotkey else { return event }
            // Esc 取消录制（默认快捷键不是 Esc，不会有歧义）。
            if event.keyCode == 53 { // Esc
                self.stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let meaningful: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
            guard !flags.isSubset(of: [.capsLock]) else { return nil }
            guard !meaningful.isDisjoint(with: flags) else {
                // 必须带至少一个修饰键，避免纯字母键被全局占用。
                self.stopRecording()
                return nil
            }
            settings.hotkeyKeyCode = Int(event.keyCode)
            settings.hotkeyModifiers = Int(flags.rawValue)
            settings.hotkeyDisplay = Self.display(modifiers: flags, characters: event.charactersIgnoringModifiers, keyCode: event.keyCode)
            self.stopRecording()
            return nil
        }
    }

    func stopRecording() {
        isRecordingHotkey = false
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
            self.hotkeyMonitor = nil
        }
    }

    /// 组合键显示文案：修饰键符号 + 键名字。特殊键给中文名，普通键取字符大写。
    static func display(modifiers: NSEvent.ModifierFlags, characters: String?, keyCode: UInt16) -> String {
        var prefix = ""
        if modifiers.contains(.control) { prefix += "⌃" }
        if modifiers.contains(.option) { prefix += "⌥" }
        if modifiers.contains(.shift) { prefix += "⇧" }
        if modifiers.contains(.command) { prefix += "⌘" }
        let keyName: String
        switch keyCode {
        case 49: keyName = "Space"
        case 53: keyName = "Esc"
        case 36: keyName = "Return"
        case 48: keyName = "Tab"
        default:
            if let chars = characters?.trimmingCharacters(in: .whitespacesAndNewlines),
               !chars.isEmpty, chars.count == 1 {
                keyName = chars.uppercased()
            } else {
                keyName = "键 \(keyCode)"
            }
        }
        return prefix + keyName
    }
}

/// 设置页。
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var viewModel: GridViewModel

    @StateObject private var state = SettingsState()

    var body: some View {
        Form {
            Section("搜索") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("防抖延迟")
                        Slider(value: Binding(
                            get: { Double(settings.searchDebounceMs) },
                            set: { settings.searchDebounceMs = Int($0.rounded()) }
                        ), in: 0...500, step: 10)
                        Text("\(settings.searchDebounceMs) 毫秒")
                            .monospacedDigit()
                            .frame(width: 80, alignment: .trailing)
                    }
                    Text("竞品普遍在 1 秒左右，输入即过滤的效果差很多。默认 120 毫秒。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("网格") {
                Stepper("列数：\(settings.gridColumns)", value: $settings.gridColumns, in: 3...12)
                Stepper("行数：\(settings.gridRows)", value: $settings.gridRows, in: 3...8)
                Text("每页 \(settings.gridColumns * settings.gridRows) 个格子。图标大小随屏幕自动缩放，改完立即重排布局。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("排序方式", selection: $settings.sortMode) {
                    ForEach(AppSortMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text("只有「手动排序」支持拖拽整理；另外两种按使用情况自动排。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("快捷键") {
                Toggle("启用快捷键呼出", isOn: $settings.hotkeyEnabled)
                HStack {
                    Text("当前快捷键")
                    Spacer()
                    Button(state.isRecordingHotkey ? "按下新组合键…" : settings.hotkeyDisplay) {
                        if state.isRecordingHotkey {
                            state.stopRecording()
                        } else {
                            state.startRecording(settings: settings)
                        }
                    }
                }
                Text("默认关闭。开启后全局生效（Carbon 注册制，无需任何权限）。点击按钮录制新组合键，需带 ⌘/⌥/⌃/⇧ 修饰键，Esc 取消录制。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("启动") {
                Toggle("开机自动启动", isOn: Binding(
                    get: { LaunchAtLogin.isEnabled },
                    set: { setLaunchAtLogin($0) }
                ))
                Text(state.launchMessage ?? LaunchAtLogin.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("启动应用后关闭面板", isOn: $settings.closeOnLaunch)
            }

            Section("外观") {
                Toggle("覆盖菜单栏", isOn: $settings.coverMenuBar)
                Text("系统不允许只盖住菜单栏而保留程序坞：开启后两者都会被盖住，关掉后两者都保留。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("布局") {
                HStack {
                    Button("导出布局备份…") { exportLayout() }
                    Button("导入布局备份…") { importLayout() }
                }
                HStack {
                    Button("导入旧启动台布局…") { importLegacyLayout() }
                    Button("恢复默认排列") { viewModel.resetLayout() }
                }
            }

            if let message = state.message {
                Section("状态") {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !viewModel.hiddenApps.isEmpty {
                Section("已隐藏的应用") {
                    ForEach(viewModel.hiddenApps) { app in
                        HStack {
                            Text(app.name)
                            Spacer()
                            Button("恢复显示") { viewModel.unhide(app) }
                        }
                    }
                }
            }

            Section {
                LabeledContent("版本", value: "0.3.0")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .disabled(state.isBusy)
        .onDisappear { state.stopRecording() }
    }

    // MARK: - 启动 / 系统设置

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.set(enabled)
            state.launchMessage = LaunchAtLogin.statusText
        } catch {
            state.launchMessage = "设置失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 布局备份

    private func exportLayout() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "L-Grid-布局备份.json"
        panel.allowedContentTypes = [.json]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try viewModel.exportLayoutData()
                try data.write(to: url, options: .atomic)
                state.message = "已导出到 \(url.lastPathComponent)"
            } catch {
                state.message = "导出失败：\(error.localizedDescription)"
            }
        }
    }

    private func importLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try Data(contentsOf: url)
                try viewModel.importLayoutData(data)
                state.message = "已导入布局备份"
            } catch {
                state.message = "导入失败：\(error.localizedDescription)"
            }
        }
    }

    private func importLegacyLayout() {
        let candidates = LegacyLaunchpadImporter.defaultDatabaseLocations()
        guard let first = candidates.first else {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.database]
            panel.message = "请选择旧版启动台的布局数据库（com.apple.dock.launchpad/db/db）"
            panel.begin { response in
                guard response == .OK, let url = panel.url else { return }
                performLegacyImport(url)
            }
            return
        }
        performLegacyImport(first)
    }

    private func performLegacyImport(_ url: URL) {
        state.isBusy = true
        // 读旧库（sqlite + bookmark 解析 + 按需要扫一遍 /Applications）在后台线程：
        // 以前整段同步跑在主线程，isBusy 根本来不及画出来，界面直接卡住
        Task { @MainActor in
            defer { state.isBusy = false }
            do {
                try await viewModel.importLegacyLayout(from: url)
                state.message = "已导入旧启动台布局"
            } catch {
                state.message = "导入失败：\(error.localizedDescription)"
            }
        }
    }
}
