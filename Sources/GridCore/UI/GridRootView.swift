// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// 网格尺寸。列数 × 行数由设置决定，图标大小按剩余空间自动缩放，保证一屏放得下。
struct GridMetrics {
    let available: CGSize
    let columns: Int
    let rows: Int

    static let horizontalPadding: CGFloat = 72
    static let rowSpacing: CGFloat = 20

    var cellWidth: CGFloat {
        max(80, (available.width - Self.horizontalPadding * 2) / CGFloat(max(1, columns)))
    }

    /// 行高扣掉行间距，保证 rows 行完整放进可用高度。
    var cellHeight: CGFloat {
        max(64, available.height / CGFloat(max(1, rows)) - Self.rowSpacing)
    }

    var iconSize: CGFloat {
        max(32, min(78, min(cellWidth * 0.64, cellHeight - 26)))
    }

    var columnSpacing: CGFloat {
        max(8, min(22, cellWidth * 0.12))
    }

    var capacity: Int { max(1, columns * rows) }
}

/// 文件夹展开层的状态。当前工具链缺少 SwiftUI 宏插件，用 @StateObject 承载状态。
/// 开合带淡入淡出——之前四处赋值都没包 withAnimation，.transition 是死代码；
/// 系统「减弱动态效果」开启时直切。
@MainActor
final class GridOverlayState: ObservableObject {
    /// 面板内确认浮层的内容。用浮层而不是 NSAlert：面板层级压过菜单栏，独立弹窗会被
    /// 压在面板下面且 runModal 独吞事件（表现就是「卡死」）；浮层在面板自己的视图树里，
    /// 不存在窗口层级问题。
    struct Confirmation {
        enum Kind {
            case trash(AppInfo)
            case trashFailed(AppInfo, reason: String)
            case rename(Folder, currentTitle: String)
        }
        let kind: Kind
    }

    @Published var openFolder: Folder?
    @Published var confirmation: Confirmation?

    func open(_ folder: Folder) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            openFolder = folder
        } else {
            withAnimation(.easeOut(duration: 0.18)) { openFolder = folder }
        }
    }

    func dismissConfirmation() {
        setConfirmation(nil)
    }

    func showConfirmation(_ kind: Confirmation.Kind) {
        setConfirmation(Confirmation(kind: kind))
    }

    private func setConfirmation(_ value: Confirmation?) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            confirmation = value
        } else if value != nil {
            withAnimation(.easeOut(duration: 0.15)) { confirmation = value }
        } else {
            withAnimation(.easeIn(duration: 0.12)) { confirmation = value }
        }
    }

    func close() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            openFolder = nil
        } else {
            withAnimation(.easeIn(duration: 0.14)) { openFolder = nil }
        }
    }
}

/// 面板根视图：极光毛玻璃背景 + 搜索框 + 分页网格。
struct GridRootView: View {
    @ObservedObject var viewModel: GridViewModel
    @ObservedObject var settings: AppSettings
    var onClose: () -> Void

    @StateObject private var overlayState = GridOverlayState()
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            ZStack {
                VisualEffectBackground()
                AuroraBackground()
                // 上下压暗一点，图标和文字在浅色壁纸上也能看清（规避 AppGrid 的坑）。
                LinearGradient(
                    colors: [.black.opacity(0.16), .clear, .black.opacity(0.26)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .contentShape(Rectangle())
            .onTapGesture { onClose() } // 点空白关闭

            VStack(spacing: 0) {
                searchField
                    .padding(.top, 34)
                    .padding(.bottom, 22)

                grid

                pageBar
            }
            .padding(.bottom, bottomInset)

            VStack {
                HStack {
                    Spacer()
                    settingsButton
                }
                Spacer()
            }
            .padding(.top, 24)
            .padding(.trailing, 28)

            if let openFolder = overlayState.openFolder {
                FolderOverlayView(folder: openFolder, viewModel: viewModel) {
                    overlayState.close()
                }
                .transition(.opacity)
                .zIndex(1)
            }

            if let confirmation = overlayState.confirmation {
                ConfirmOverlayView(
                    confirmation: confirmation,
                    viewModel: viewModel,
                    overlayState: overlayState,
                    onClosePanel: onClose
                )
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .onAppear { searchFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: .gridPanelDidShow)) { _ in
            searchFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .gridPanelDidHide)) { _ in
            viewModel.clearSearch()
            overlayState.openFolder = nil
            overlayState.confirmation = nil
        }
    }

    /// 底部留白：程序坞即使自动隐藏也会从底部弹出，网格必须整体上移避让。
    private var bottomInset: CGFloat {
        settings.coverMenuBar ? 76 : 116
    }

    private var settingsButton: some View {
        Button {
            NotificationCenter.default.post(name: .gridOpenSettings, object: nil)
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 16, weight: .medium))
                .panelWhite(0.86)
                .frame(width: 38, height: 38)
                .gridGlass(in: Circle())
        }
        .buttonStyle(.plain)
        .help("设置")
        .accessibilityLabel("设置")
    }

    // MARK: - 搜索框

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .panelWhite(0.55)
            TextField("搜索应用、拼音或缩写", text: $viewModel.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .foregroundStyle(.white)
                .focused($searchFocused)
                .onSubmit { launchFirstResult() }
            if !viewModel.query.isEmpty {
                Button {
                    viewModel.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .panelWhite(0.55)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 460)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .gridGlass(in: Capsule(), tint: .white.opacity(0.07))
        .shadow(color: .black.opacity(0.20), radius: 20, y: 10)
        .onExitCommand { // Esc：有搜索词先清空，否则关闭
            if viewModel.query.isEmpty { onClose() } else { viewModel.clearSearch() }
        }
    }

    // MARK: - 网格

    private var grid: some View {
        GeometryReader { geo in
            let metrics = GridMetrics(available: geo.size,
                                      columns: max(2, settings.gridColumns),
                                      rows: max(2, settings.gridRows))
            gridContent(metrics: metrics, size: geo.size)
        }
    }

    @ViewBuilder
    private func gridContent(metrics: GridMetrics, size: CGSize) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: metrics.columnSpacing),
                            count: metrics.columns)

        if viewModel.effectiveQuery.isEmpty {
            pagedStrip(metrics: metrics, columns: columns, size: size)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: GridMetrics.rowSpacing) {
                    ForEach(Array(viewModel.pageItems.enumerated()), id: \.element.id) { index, item in
                        cell(for: item, index: index, metrics: metrics, page: viewModel.currentPage)
                    }
                }
                .padding(.horizontal, GridMetrics.horizontalPadding)
                .padding(.bottom, 24)
            }
            .overlay {
                if viewModel.pageItems.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 22, weight: .medium))
                        Text("没有匹配的应用")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .panelWhite(0.76)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 20)
                    // 内容层不用玻璃（materials.md：Liquid Glass 属于功能控件层），
                    // 实底 + 低透明白即可，还省掉一层背景折射。
                    .background(.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
            }
        }
    }

    /// 跟手翻页：上一页/当前页/下一页三页横排成条带，
    /// 偏移由 viewModel.pagePan 驱动——双指滑多少页面动多少，松手后弹簧沉降。
    /// 动画只发生在这条内容层上，不碰底下的全屏毛玻璃（竞品清单红线）。
    private func pagedStrip(metrics: GridMetrics, columns: [GridItem], size: CGSize) -> some View {
        HStack(spacing: 0) {
            ForEach(-1...1, id: \.self) { delta in
                pageGrid(page: viewModel.currentPage + delta, metrics: metrics, columns: columns)
                    .frame(width: size.width, height: size.height)
            }
        }
        .offset(x: -size.width + viewModel.pagePan)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .clipped()
        .onAppear { viewModel.pageViewportWidth = size.width }
        .onChange(of: size.width) { _, newWidth in
            viewModel.pageViewportWidth = newWidth
        }
        .overlay {
            if viewModel.sortedApps.isEmpty && viewModel.effectiveQuery.isEmpty {
                emptyStateCard
            }
        }
    }

    /// 无应用 / 全部隐藏时的空态卡片（以前只有搜索无结果有卡片，这里是一片空白）。
    private var emptyStateCard: some View {
        VStack(spacing: 10) {
            Image(systemName: viewModel.hiddenApps.isEmpty ? "square.grid.3x3" : "eye.slash")
                .font(.system(size: 22, weight: .medium))
            Text(viewModel.hiddenApps.isEmpty ? "没有找到应用" : "所有应用都已隐藏，可在设置里恢复显示")
                .font(.system(size: 15, weight: .medium))
                .multilineTextAlignment(.center)
        }
        .panelWhite(0.76)
        .padding(.horizontal, 30)
        .padding(.vertical, 24)
        .background(.white.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 条带中的一页。
    private func pageGrid(page: Int, metrics: GridMetrics, columns: [GridItem]) -> some View {
        LazyVGrid(columns: columns, spacing: GridMetrics.rowSpacing) {
            ForEach(Array(viewModel.items(forPage: page).enumerated()), id: \.element.id) { index, item in
                cell(for: item, index: index, metrics: metrics, page: page)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(.horizontal, GridMetrics.horizontalPadding)
        .background(
            GridEmptyDropArea { payload in
                viewModel.dropOnEmptyArea(payload)
            } onDragStateChange: { dragging in
                viewModel.setDragging(dragging)
            } onClick: {
                onClose()
            }
        )
    }

    @ViewBuilder
    private func cell(for item: LayoutItem, index: Int, metrics: GridMetrics, page: Int) -> some View {
        switch item {
        case .app(let path):
            if let app = viewModel.app(at: path) {
                AppCell(app: app,
                        iconSize: metrics.iconSize,
                        isHighlighted: viewModel.highlightedPath == path)
                    .overlay {
                        GridCellOverlay(
                            payload: .app(path: path, page: page, index: index),
                            pageIndex: page,
                            itemIndex: index,
                            iconSize: metrics.iconSize,
                            menuActions: menuActions(for: item),
                            canDrag: settings.sortMode == .manual && viewModel.effectiveQuery.isEmpty,
                            dragIcon: nil,
                            appRevision: app.revision,
                            accessibilityTitle: app.name,
                            onClick: { handleClick(item) },
                            onMenuAction: { handleMenuAction($0, item: item) },
                            onDrop: { payload, intent in viewModel.applyDrop(payload, intent) },
                            onDragStateChange: { viewModel.setDragging($0) },
                            onHover: { _, _ in },
                            onFolderImage: { id in folderPreviewImage(id) }
                        )
                    }
            }
        case .folder(let folder):
            FolderCell(title: viewModel.folderTitle(folder),
                       members: viewModel.members(of: folder),
                       iconSize: metrics.iconSize)
                .overlay {
                    GridCellOverlay(
                        payload: .folder(id: folder.id, page: page, index: index),
                        pageIndex: page,
                        itemIndex: index,
                        iconSize: metrics.iconSize,
                        menuActions: menuActions(for: item),
                        canDrag: settings.sortMode == .manual && viewModel.effectiveQuery.isEmpty,
                        dragIcon: nil,
                        appRevision: 0,
                        accessibilityTitle: viewModel.folderTitle(folder),
                        onClick: { handleClick(item) },
                        onMenuAction: { handleMenuAction($0, item: item) },
                        onDrop: { payload, intent in viewModel.applyDrop(payload, intent) },
                        onDragStateChange: { viewModel.setDragging($0) },
                        onHover: { _, _ in },
                        onFolderImage: { id in folderPreviewImage(id) }
                    )
                }
        }
    }

    private func folderPreviewImage(_ id: UUID) -> NSImage? {
        let folder = LayoutMutations.folder(id: id, from: viewModel.layout)
        return FolderPreviewRenderer.image(members: viewModel.members(of: folder), size: 64)
    }

    // MARK: - 交互

    private func handleClick(_ item: LayoutItem) {
        switch item {
        case .app(let path):
            if let app = viewModel.app(at: path) {
                viewModel.launch(app)
                if settings.closeOnLaunch { onClose() }
            }
        case .folder(let folder):
            overlayState.open(folder)
        }
    }

    private func launchFirstResult() {
        guard !viewModel.effectiveQuery.isEmpty else { return }
        guard let first = viewModel.searchResults.first else { return }
        viewModel.launch(first)
        if settings.closeOnLaunch { onClose() }
    }

    private func menuActions(for item: LayoutItem) -> [MenuAction] {
        switch item {
        case .app:
            return [
                MenuAction(id: "open", title: "打开"),
                MenuAction(id: "reveal", title: "在访达中显示"),
                MenuAction(id: "locate", title: "在布局中显示"),
                MenuAction(id: "hide", title: "隐藏", isSeparatorBefore: true),
                MenuAction(id: "trash", title: "移到废纸篓…", isDestructive: true),
            ]
        case .folder:
            return [
                MenuAction(id: "open", title: "打开"),
                MenuAction(id: "rename", title: "重命名…"),
                MenuAction(id: "dissolve", title: "解散文件夹", isSeparatorBefore: true),
                MenuAction(id: "locate", title: "在布局中显示"),
            ]
        }
    }

    private func handleMenuAction(_ actionID: String, item: LayoutItem) {
        switch item {
        case .app(let path):
            guard let app = viewModel.app(at: path) else { return }
            switch actionID {
            case "open":
                handleClick(item)
            case "reveal":
                viewModel.revealInFinder(app)
            case "locate":
                viewModel.locateInLayout(path: path)
            case "hide":
                viewModel.hide(app)
            case "trash":
                overlayState.showConfirmation(.trash(app))
            default:
                break
            }
        case .folder(let folder):
            switch actionID {
            case "open":
                overlayState.open(folder)
            case "rename":
                overlayState.showConfirmation(.rename(folder, currentTitle: viewModel.folderTitle(folder)))
            case "dissolve":
                viewModel.dissolveFolder(folder.id)
            case "locate":
                viewModel.locateFolder(folder.id)
            default:
                break
            }
        }
    }

    // MARK: - 页码

    private var pageBar: some View {
        VStack(spacing: 8) {
            if viewModel.pageCount > 1 {
                HStack(spacing: 7) {
                    ForEach(0..<viewModel.pageCount, id: \.self) { index in
                        Capsule()
                            // 0.34 在深色玻璃上约 2.6:1，低于非文本控件 3:1 的感知门槛，提到 0.5。
                            .fill(index == viewModel.currentPage ? Color.white : Color.white.opacity(0.5))
                            .frame(width: index == viewModel.currentPage ? 20 : 7, height: 7)
                            .contentShape(Rectangle().inset(by: -6))
                            .onTapGesture { viewModel.turnPage(to: index) }
                            // 与条带沉降用同一个 spring，页码点和页面才不会各动各的
                            .animation(.spring(response: 0.34, dampingFraction: 0.9), value: viewModel.currentPage)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .gridGlass(in: Capsule(), tint: .white.opacity(0.03))
            }
            Text(hintText)
                .font(.system(size: 11, weight: .medium))
                // 全屏对比度最低的文字提到 0.72，浅色壁纸下也能读清
                .panelWhite(0.72)
        }
        .frame(height: 48)
    }

    private var hintText: String {
        if !viewModel.effectiveQuery.isEmpty {
            return "回车打开首个结果 · Esc 退出搜索"
        }
        if settings.sortMode != .manual {
            return "当前按\(settings.sortMode.title)排序，切回手动排序可拖拽整理"
        }
        return "拖动排序 · 拖到图标上建文件夹 · Esc 关闭"
    }
}

/// 面板固定暗色，文字层级用白色透明度表达。系统「增强对比度」开启时整体提亮一档：
/// 最低的两档（0.42 路径文字约 4.0:1、0.34 页码点约 2.6:1）会跌破 WCAG AA，
/// 提亮 0.2 后到 0.62 / 0.54，重新过线。
/// 用 NSWorkspace 读而不用 @Environment：CLT 工具链缺 SwiftUI 宏插件，@Environment 不可用；
/// 代价是面板打开期间切换该设置不即时生效，下次呼出生效，可接受。
struct PanelWhiteModifier: ViewModifier {
    let opacity: Double

    func body(content: Content) -> some View {
        let boosted = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        return content.foregroundStyle(.white.opacity(boosted ? min(1.0, opacity + 0.2) : opacity))
    }
}

extension View {
    func panelWhite(_ opacity: Double) -> some View {
        modifier(PanelWhiteModifier(opacity: opacity))
    }

    @MainActor
    func gridGlass<S: Shape>(
        in shape: S,
        tint: Color = .white.opacity(0.05)
    ) -> AnyView {
        if #available(macOS 26.0, *) {
            // 不用 interactive 玻璃：它自带手势追踪，会吞掉按钮的第一下点击
            return AnyView(glassEffect(Glass.regular.tint(tint), in: shape))
        }
        return AnyView(self.background(.ultraThinMaterial).clipShape(shape))
    }
}

/// 静态极光叠加在桌面壁纸的毛玻璃上；不播动画，避免增加全屏重绘成本。
/// 面板刻意固定为暗色（格子里的文字全部按白字设计），下层的
/// VisualEffectBackground 虽然深浅色自适应，但会被这层极光压暗盖住。
private struct AuroraBackground: View {
    var body: some View {
        GeometryReader { proxy in
            let diameter = max(proxy.size.width, proxy.size.height) * 0.9
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.025, green: 0.055, blue: 0.12).opacity(0.76),
                        Color(red: 0.035, green: 0.04, blue: 0.10).opacity(0.56),
                        Color.black.opacity(0.62),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                glow(Color(red: 0.08, green: 0.65, blue: 0.78), opacity: 0.28, diameter: diameter)
                    .position(x: proxy.size.width * 0.10, y: proxy.size.height * 0.02)
                glow(Color(red: 0.48, green: 0.20, blue: 0.78), opacity: 0.30, diameter: diameter)
                    .position(x: proxy.size.width * 0.92, y: proxy.size.height * 0.34)
                glow(Color(red: 0.12, green: 0.28, blue: 0.72), opacity: 0.22, diameter: diameter)
                    .position(x: proxy.size.width * 0.52, y: proxy.size.height * 1.04)
            }
        }
        .allowsHitTesting(false)
    }

    private func glow(_ color: Color, opacity: Double, diameter: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(
                colors: [color.opacity(opacity), color.opacity(opacity * 0.45), .clear],
                center: .center,
                startRadius: 0,
                endRadius: diameter / 2
            ))
            .frame(width: diameter, height: diameter)
    }
}

/// 全屏毛玻璃背景，深浅色自适应。
struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
