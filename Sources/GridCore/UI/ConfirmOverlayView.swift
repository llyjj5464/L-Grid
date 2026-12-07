// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// 重命名输入框的文本状态。当前工具链缺少 SwiftUI 宏插件（@State 不可用），
/// 用 @StateObject 承载。
@MainActor
final class RenameDraft: ObservableObject {
    @Published var text: String

    init(text: String) {
        self.text = text
    }
}

/// 浮层配色。面板固定暗色，浮层跟着同一套蓝 / 红，不跟随系统强调色。
private enum OverlayPalette {
    static let accent = Color(red: 0.36, green: 0.72, blue: 0.98)
    static let accentDeep = Color(red: 0.16, green: 0.48, blue: 0.90)
    static let danger = Color(red: 0.98, green: 0.36, blue: 0.34)
    static let dangerDeep = Color(red: 0.84, green: 0.18, blue: 0.20)
    static let warning = Color(red: 1.0, green: 0.68, blue: 0.24)
    /// 卡片玻璃的压暗色调：小卡片上文字多，比文件夹展开层压得更暗才读得清。
    static let cardTint = Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.34)
    static let cardCorner: CGFloat = 24
    static let controlCorner: CGFloat = 10
}

/// 按钮悬停态。同样因为没有 @State，用 @StateObject 承载。
@MainActor
private final class HoverFlag: ObservableObject {
    @Published var isHovering = false
}

/// 浮层里的按钮：次要 / 主要 / 危险三种角色，悬停与按下都有反馈。
private struct OverlayButton: View {
    enum Role {
        case secondary
        case primary
        case destructive
    }

    let title: String
    let role: Role
    var shortcut: KeyboardShortcut?
    let action: () -> Void

    @StateObject private var hover = HoverFlag()

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .frame(minWidth: 88)
                .frame(height: 36)
                .padding(.horizontal, 16)
                .background(fill)
                .overlay {
                    RoundedRectangle(cornerRadius: OverlayPalette.controlCorner, style: .continuous)
                        .strokeBorder(.white.opacity(borderOpacity), lineWidth: 1)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: OverlayPalette.controlCorner, style: .continuous)
                        .fill(.white.opacity(hover.isHovering ? 0.12 : 0))
                }
                .shadow(color: glow.opacity(role == .secondary ? 0 : 0.32), radius: 10, y: 4)
                .contentShape(RoundedRectangle(cornerRadius: OverlayPalette.controlCorner, style: .continuous))
        }
        .buttonStyle(OverlayPressStyle())
        .onHover { hovering in
            MainActor.assumeIsolated { hover.isHovering = hovering }
        }
        .optionalShortcut(shortcut)
    }

    @ViewBuilder
    private var fill: some View {
        let shape = RoundedRectangle(cornerRadius: OverlayPalette.controlCorner, style: .continuous)
        switch role {
        case .secondary:
            shape.fill(.white.opacity(hover.isHovering ? 0.18 : 0.10))
        case .primary:
            shape.fill(LinearGradient(colors: [OverlayPalette.accent, OverlayPalette.accentDeep],
                                      startPoint: .top, endPoint: .bottom))
        case .destructive:
            shape.fill(LinearGradient(colors: [OverlayPalette.danger, OverlayPalette.dangerDeep],
                                      startPoint: .top, endPoint: .bottom))
        }
    }

    private var borderOpacity: Double {
        guard role == .secondary else { return 0.18 }
        return hover.isHovering ? 0.30 : 0.16
    }

    private var glow: Color {
        role == .destructive ? OverlayPalette.dangerDeep : OverlayPalette.accentDeep
    }
}

/// 自绘按钮只保留按下时的整体压暗；不做缩放，避免触发动画重算。
private struct OverlayPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

private extension View {
    @ViewBuilder
    func optionalShortcut(_ shortcut: KeyboardShortcut?) -> some View {
        if let shortcut {
            keyboardShortcut(shortcut)
        } else {
            self
        }
    }
}

/// 面板内确认浮层（移到废纸篓确认 / 失败提示 / 重命名文件夹）。
///
/// 不用 NSAlert：面板层级压过菜单栏（mainMenu+1），独立弹窗会被压在面板下面，
/// runModal 又独吞键盘鼠标事件，表现就是「卡死」——抬 alert 窗口层级在部分机器上
/// 依然被挡。浮层挂在面板自己的视图树里，物理上不存在层级问题。
struct ConfirmOverlayView: View {
    let confirmation: GridOverlayState.Confirmation
    @ObservedObject var viewModel: GridViewModel
    @ObservedObject var overlayState: GridOverlayState
    /// 收起整个面板（「在访达中显示」时必须先收面板，否则定位结果看不见）。
    var onClosePanel: () -> Void

    @StateObject private var draft: RenameDraft
    @FocusState private var nameFieldFocused: Bool

    init(confirmation: GridOverlayState.Confirmation,
         viewModel: GridViewModel,
         overlayState: GridOverlayState,
         onClosePanel: @escaping () -> Void) {
        self.confirmation = confirmation
        self.viewModel = viewModel
        self.overlayState = overlayState
        self.onClosePanel = onClosePanel
        if case .rename(_, let currentTitle) = confirmation.kind {
            _draft = StateObject(wrappedValue: RenameDraft(text: currentTitle))
        } else {
            _draft = StateObject(wrappedValue: RenameDraft(text: ""))
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.42)
                .contentShape(Rectangle())
                .onTapGesture { overlayState.dismissConfirmation() } // 点空白取消

            card
        }
        .onAppear {
            if case .rename = confirmation.kind {
                nameFieldFocused = true
            }
        }
    }

    // MARK: - 卡片

    private var card: some View {
        VStack(spacing: 20) {
            header

            VStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                messageContent
            }

            buttonRow
        }
        .padding(.horizontal, 28)
        .padding(.top, 30)
        .padding(.bottom, 24)
        .frame(width: 400)
        .gridGlass(
            in: RoundedRectangle(cornerRadius: OverlayPalette.cardCorner, style: .continuous),
            tint: OverlayPalette.cardTint
        )
        .overlay {
            // 上亮下暗的描边：玻璃边缘的高光，立体感比等亮度的线更好。
            RoundedRectangle(cornerRadius: OverlayPalette.cardCorner, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.07)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(0.45), radius: 44, y: 20)
        // 卡片整体按暗色渲染：自绘输入框的光标 / 选区颜色跟随外观，否则浅色模式下
        // 黑光标落在深色输入框上会看不见。
        .environment(\.colorScheme, .dark)
    }

    private var title: String {
        switch confirmation.kind {
        case .trash(let app):
            return "将“\(app.name)”移到废纸篓？"
        case .trashFailed(let app, _):
            return "无法将“\(app.name)”移到废纸篓"
        case .rename:
            return "重命名文件夹"
        }
    }

    /// 顶部标识：涉及具体应用时给应用图标 + 角标，重命名给文件夹符号。
    @ViewBuilder
    private var header: some View {
        switch confirmation.kind {
        case .trash(let app):
            appBadge(app, symbol: "trash.fill", color: OverlayPalette.danger)
        case .trashFailed(let app, _):
            appBadge(app, symbol: "exclamationmark", color: OverlayPalette.warning)
        case .rename:
            symbolBadge("folder.fill", color: OverlayPalette.accent)
        }
    }

    private func appBadge(_ app: AppInfo, symbol: String, color: Color) -> some View {
        AppIconView(app: app, size: 68)
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(color))
                    .overlay { Circle().strokeBorder(.black.opacity(0.28), lineWidth: 1.5) }
                    .offset(x: 5, y: 5)
            }
    }

    private func symbolBadge(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 26, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 60, height: 60)
            .gridGlass(
                in: RoundedRectangle(cornerRadius: 18, style: .continuous),
                tint: color.opacity(0.16)
            )
    }

    // MARK: - 正文

    @ViewBuilder
    private var messageContent: some View {
        switch confirmation.kind {
        case .trash(let app):
            VStack(spacing: 10) {
                Text("应用会被移到废纸篓，你可以从废纸篓中还原。需要管理员权限的应用可能失败。")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.74))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                // 删除是不可逆操作，把实际路径摆出来让用户核对。
                Text(app.path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(app.path)
            }

        case .trashFailed(_, let reason):
            VStack(spacing: 12) {
                Text(reason)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.62))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background {
                        RoundedRectangle(cornerRadius: OverlayPalette.controlCorner, style: .continuous)
                            .fill(OverlayPalette.warning.opacity(0.10))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: OverlayPalette.controlCorner, style: .continuous)
                            .strokeBorder(OverlayPalette.warning.opacity(0.24), lineWidth: 1)
                    }

                Text("该应用可能需要管理员权限才能删除。可以改在访达中显示，手动拖入废纸篓。")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.74))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .rename:
            renameField
        }
    }

    private var renameField: some View {
        HStack(spacing: 10) {
            Image(systemName: "textformat")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            TextField("文件夹名称", text: $draft.text)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .focused($nameFieldFocused)
                .onSubmit { commitRename() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(0.09))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    nameFieldFocused ? OverlayPalette.accent : .white.opacity(0.16),
                    lineWidth: nameFieldFocused ? 1.5 : 1
                )
        }
        .animation(.easeOut(duration: 0.12), value: nameFieldFocused)
    }

    private var buttonRow: some View {
        HStack(spacing: 10) {
            Spacer()
            switch confirmation.kind {
            case .trash(let app):
                OverlayButton(title: "取消", role: .secondary, shortcut: .cancelAction) {
                    overlayState.dismissConfirmation()
                }
                OverlayButton(title: "移到废纸篓", role: .destructive) {
                    confirmTrash(app)
                }
            case .trashFailed(let app, _):
                OverlayButton(title: "好", role: .secondary, shortcut: .cancelAction) {
                    overlayState.dismissConfirmation()
                }
                OverlayButton(title: "在访达中显示", role: .primary, shortcut: .defaultAction) {
                    revealInFinder(app)
                }
            case .rename:
                OverlayButton(title: "取消", role: .secondary, shortcut: .cancelAction) {
                    overlayState.dismissConfirmation()
                }
                OverlayButton(title: "保存", role: .primary, shortcut: .defaultAction) {
                    commitRename()
                }
            }
        }
    }

    // MARK: - 动作

    private func confirmTrash(_ app: AppInfo) {
        overlayState.dismissConfirmation()
        // 失败时给出显式反馈（浮层），不能静默——否则用户体感就是「点了没反应」。
        viewModel.uninstall(app) { error in
            overlayState.showConfirmation(.trashFailed(app, reason: error.localizedDescription))
        }
    }

    private func revealInFinder(_ app: AppInfo) {
        overlayState.dismissConfirmation()
        // 先收起面板再定位，否则面板盖着屏幕看不见访达。
        onClosePanel()
        viewModel.revealInFinder(app)
    }

    private func commitRename() {
        guard case .rename(let folder, _) = confirmation.kind else { return }
        let title = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        overlayState.dismissConfirmation()
        guard !title.isEmpty else { return }
        viewModel.renameFolder(folder.id, to: title)
    }
}
