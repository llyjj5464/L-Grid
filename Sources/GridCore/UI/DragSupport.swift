// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// 拖拽数据的自定义剪贴板类型。
enum GridDrag {
    static let type = NSPasteboard.PasteboardType("dev.lgrid.grid-item")
}

/// 右键菜单项描述。由 SwiftUI 组装，AppKit 负责弹出。
struct MenuAction: Identifiable {
    let id: String
    let title: String
    var isDestructive: Bool = false
    var isSeparatorBefore: Bool = false
}

// MARK: - 剪贴板读写

extension NSPasteboard {
    /// 写入拖拽数据。带 fileURL 时，拖到程序坞也能被接受。
    func writeGridPayload(_ payload: DragPayload, fileURL: URL? = nil) {
        clearContents()
        var types: [NSPasteboard.PasteboardType] = [GridDrag.type]
        if fileURL != nil { types.append(.fileURL) }
        declareTypes(types, owner: nil)

        if let fileURL {
            setString(fileURL.path, forType: .fileURL)
        }
        if let data = try? JSONEncoder().encode(payload),
           let json = String(data: data, encoding: .utf8) {
            setString(json, forType: GridDrag.type)
        }
    }

    /// 读取拖拽数据。
    func readGridPayload() -> DragPayload? {
        guard let json = string(forType: GridDrag.type),
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(DragPayload.self, from: data)
    }
}

// MARK: - 单元格覆盖层

/// 单元格上的 AppKit 覆盖层：接管点击、右键菜单、拖拽源与拖拽目标。
///
/// 之所以用 AppKit 而不是 SwiftUI 的 draggable：SwiftUI 的拖拽无法把 .app 的文件
/// URL 交给程序坞，而这里同时写进剪贴板，拖到程序坞可直接添加。
final class GridCellView: NSView, NSDraggingSource {
    // MARK: 配置

    var payload: DragPayload?
    var pageIndex: Int = 0
    var itemIndex: Int = 0
    var iconSize: CGFloat = 64
    var menuActions: [MenuAction] = []
    var canDrag: Bool = true
    /// 拖拽预览用的图标，由 SwiftUI 侧已加载好的图提供。
    var dragIcon: NSImage?
    /// 应用包修订号，用于命中图标缓存。
    var appRevision: Double = 0

    var onClick: (() -> Void)?
    var onMenuAction: ((String) -> Void)?
    var onDrop: ((DragPayload, DropIntent) -> Void)?
    var onDragStateChange: ((Bool) -> Void)?
    var onHover: ((Bool, DropIntent?) -> Void)?
    /// VoiceOver 读出的标题（应用名 / 文件夹名）。
    var accessibilityTitle: String?

    // MARK: 内部状态

    private var mouseDownPoint = NSPoint.zero
    private var dragging = false
    private var hoverIntent: DropIntent?
    private var mouseHovered = false

    /// 全局只允许一个格子处于 hover 态。视图随翻页 / 重排被 SwiftUI 重建时
    /// `mouseExited` 可能不送达，各记各的状态会留下多个描边框（看起来像好几个
    /// 应用被选中）；新的 mouseEntered 先清掉旧的，面板显隐时统一清场。
    @MainActor private static weak var hoveredCell: GridCellView?

    @MainActor
    static func clearHover() {
        hoveredCell?.clearHover()
        hoveredCell = nil
    }

    @MainActor
    private func clearHover() {
        guard mouseHovered else { return }
        mouseHovered = false
        needsDisplay = true
    }

    // MARK: 鼠标

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard canDrag, payload != nil, !dragging else { return }
        let dx = event.locationInWindow.x - mouseDownPoint.x
        let dy = event.locationInWindow.y - mouseDownPoint.y
        guard hypot(dx, dy) > 4 else { return }
        dragging = true
        beginDrag(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard !dragging else { return }
        onClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        showMenu(with: event)
    }

    // MARK: 悬停

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        if Self.hoveredCell !== self {
            Self.hoveredCell?.clearHover()
            Self.hoveredCell = self
        }
        mouseHovered = true
        needsDisplay = true
        onHover?(true, nil)
    }

    override func mouseExited(with event: NSEvent) {
        if Self.hoveredCell === self { Self.hoveredCell = nil }
        clearHover()
        onHover?(false, nil)
    }

    // MARK: 拖拽源

    private func beginDrag(with event: NSEvent) {
        guard let payload else { return }
        let writer = GridPasteboardWriter(payload: payload, fileURL: dragFileURL())
        let item = NSDraggingItem(pasteboardWriter: writer)
        let image = dragImage()
        let size = image.size
        item.setDraggingFrame(NSRect(x: 0, y: 0, width: size.width, height: size.height), contents: image)

        onDragStateChange?(true)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    /// 拖拽预览图：应用图标或文件夹缩略图，缩到与网格内一致的尺寸并补阴影。
    /// 缓存里是高分辨率大图（比屏幕上最大 78pt 大一倍多），直接拿去当拖拽帧会显得巨大。
    private func dragImage() -> NSImage {
        let source: NSImage?
        if let dragIcon {
            source = dragIcon
        } else if let path = payload?.appPath,
                  let icon = IconCache.shared.cachedIcon(for: path, revision: appRevision) {
            source = icon
        } else if let id = payload?.folderID,
                  let image = folderPreviewImage(folderID: id) {
            source = image
        } else {
            source = NSImage(systemSymbolName: "app", accessibilityDescription: nil)
        }

        // 不改缓存对象本身的 size（它正被 AppIconView 使用），重绘一份缩小的副本
        let side = max(iconSize, 16)
        let margin: CGFloat = 14 // 留出阴影空间
        let canvas = NSImage(size: NSSize(width: side + margin * 2, height: side + margin * 2))
        canvas.lockFocus()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.set()
        source?.draw(in: NSRect(x: margin, y: margin, width: side, height: side),
                     from: .zero, operation: .copy, fraction: 1)
        canvas.unlockFocus()
        return canvas
    }

    /// 拖到程序坞时需要给出 .app 的文件 URL。
    private func dragFileURL() -> URL? {
        guard let path = payload?.appPath else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// 文件夹缩略图：取前 4 个成员图标拼贴。
    private func folderPreviewImage(folderID: UUID) -> NSImage? {
        guard let onFolderImage = onFolderImageProvider else { return nil }
        return onFolderImage(folderID)
    }

    /// 由 SwiftUI 注入：生成文件夹缩略图。
    var onFolderImageProvider: ((UUID) -> NSImage?)?

    // MARK: NSDraggingSource

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        dragging = false
        onDragStateChange?(false)
    }

    // MARK: NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateHover(sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateHover(sender)
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo) {
        hoverIntent = nil
        onHover?(false, nil)
        needsDisplay = true
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.readGridPayload() != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let payload = sender.draggingPasteboard.readGridPayload() else { return false }
        let intent = intent(for: sender.draggingLocation, payload: payload)
        onDrop?(payload, intent)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        hoverIntent = nil
        onHover?(false, nil)
        needsDisplay = true
    }

    /// 悬停时判断落点意图：落在图标上=合并成文件夹，落在两侧=插入排序。
    private func updateHover(_ sender: NSDraggingInfo) {
        let intent = self.intent(for: sender.draggingLocation, payload: nil)
        if intent != hoverIntent {
            hoverIntent = intent
            onHover?(true, intent)
            needsDisplay = true
        }
    }

    private func intent(for location: NSPoint, payload: DragPayload?) -> DropIntent {
        let frame = iconFrame
        if frame.contains(location) {
            return .merge(page: pageIndex, index: itemIndex)
        }
        let ratio = bounds.width > 0 ? location.x / bounds.width : 0.5
        if ratio < 0.25 {
            return .insertBefore(page: pageIndex, index: itemIndex)
        }
        return .insertAfter(page: pageIndex, index: itemIndex)
    }

    /// 图标在 AppKit 坐标系里的位置（AppKit 原点在左下）。
    private var iconFrame: NSRect {
        NSRect(x: (bounds.width - iconSize) / 2,
               y: bounds.height - iconSize,
               width: iconSize,
               height: iconSize)
    }

    // MARK: 绘制

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // 拖拽落点高亮优先；普通鼠标悬停描一圈与格子高亮一致的白框
        if let intent = hoverIntent {
            switch intent {
            case .merge:
                // 整格橙框：合并成文件夹 / 加入文件夹
                NSColor.systemOrange.withAlphaComponent(0.9).setStroke()
                let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14)
                path.lineWidth = 2.5
                path.stroke()
            case .insertBefore, .insertAfter:
                // Launchpad 式竖直插入线，比整格描边更能区分插到前面还是后面
                NSColor.systemBlue.withAlphaComponent(0.95).setFill()
                let height = bounds.height * 0.62
                let x: CGFloat
                if intent == .insertBefore(page: pageIndex, index: itemIndex) {
                    x = bounds.minX + 2
                } else {
                    x = bounds.maxX - 5
                }
                let line = NSRect(x: x, y: bounds.midY - height / 2, width: 3, height: height)
                NSBezierPath(roundedRect: line, xRadius: 1.5, yRadius: 1.5).fill()
            }
            return
        }

        if mouseHovered {
            NSColor.white.withAlphaComponent(0.22).setStroke()
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14)
            path.lineWidth = 1
            path.stroke()
        }
    }

    // MARK: 右键菜单

    private func showMenu(with event: NSEvent) {
        guard !menuActions.isEmpty else { return }
        menuItems = menuActions
        let menu = NSMenu()
        for (index, action) in menuActions.enumerated() {
            if action.isSeparatorBefore {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: action.title, action: #selector(menuItemSelected(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            if action.isDestructive {
                item.attributedTitle = NSAttributedString(
                    string: action.title,
                    attributes: [.foregroundColor: NSColor.systemRed]
                )
            }
            menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    private var menuItems: [MenuAction] = []

    @objc private func menuItemSelected(_ sender: NSMenuItem) {
        let index = sender.tag
        guard menuItems.indices.contains(index) else { return }
        onMenuAction?(menuItems[index].id)
    }
}

/// 把拖拽数据写进剪贴板：自定义类型 + 应用文件 URL（程序坞需要）。
private final class GridPasteboardWriter: NSObject, NSPasteboardWriting {
    private let payload: DragPayload
    private let fileURL: URL?
    private let json: String?

    init(payload: DragPayload, fileURL: URL?) {
        self.payload = payload
        self.fileURL = fileURL
        if let data = try? JSONEncoder().encode(payload) {
            json = String(data: data, encoding: .utf8)
        } else {
            json = nil
        }
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types: [NSPasteboard.PasteboardType] = [GridDrag.type]
        if fileURL != nil { types.append(.fileURL) }
        return types
    }

    func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        []
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        switch type {
        case .fileURL:
            return fileURL?.path
        case GridDrag.type:
            return json
        default:
            return nil
        }
    }
}

// MARK: - SwiftUI 桥接

/// 把 GridCellView 放进 SwiftUI。
struct GridCellOverlay: NSViewRepresentable {
    var payload: DragPayload?
    var pageIndex: Int
    var itemIndex: Int
    var iconSize: CGFloat
    var menuActions: [MenuAction]
    var canDrag: Bool
    var dragIcon: NSImage?
    var appRevision: Double
    /// VoiceOver 读出的标题（应用名 / 文件夹名）。
    var accessibilityTitle: String?

    var onClick: () -> Void
    var onMenuAction: (String) -> Void
    var onDrop: (DragPayload, DropIntent) -> Void
    var onDragStateChange: (Bool) -> Void
    var onHover: (Bool, DropIntent?) -> Void
    var onFolderImage: (UUID) -> NSImage?

    func makeNSView(context: Context) -> GridCellView {
        let view = GridCellView()
        view.wantsLayer = true
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: GridCellView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: GridCellView) {
        view.payload = payload
        view.pageIndex = pageIndex
        view.itemIndex = itemIndex
        view.iconSize = iconSize
        view.menuActions = menuActions
        view.canDrag = canDrag
        view.dragIcon = dragIcon
        view.appRevision = appRevision
        view.accessibilityTitle = accessibilityTitle
        view.onFolderImageProvider = onFolderImage
        view.onClick = onClick
        view.onMenuAction = onMenuAction
        view.onDrop = onDrop
        view.onDragStateChange = onDragStateChange
        view.onHover = onHover
        // VoiceOver：cell 是纯 NSView，不设置的话聚焦不到任何图标
        if let accessibilityTitle {
            view.setAccessibilityElement(true)
            view.setAccessibilityLabel(accessibilityTitle)
            view.setAccessibilityRole(.button)
            view.setAccessibilityHelp("点按打开，右键显示更多操作")
        } else {
            view.setAccessibilityElement(false)
        }
    }
}

/// 网格空白处的落点：拖到空白区放到当前页末尾。
struct GridEmptyDropArea: NSViewRepresentable {
    var onDrop: (DragPayload) -> Void
    var onDragStateChange: (Bool) -> Void
    /// 点击空白处（不在任何图标上）时回调，用于关闭面板。
    var onClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> EmptyDropView {
        let view = EmptyDropView()
        view.wantsLayer = true
        view.onDrop = onDrop
        view.onDragStateChange = onDragStateChange
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: EmptyDropView, context: Context) {
        nsView.onDrop = onDrop
        nsView.onDragStateChange = onDragStateChange
        nsView.onClick = onClick
    }
}

final class EmptyDropView: NSView {
    var onDrop: ((DragPayload) -> Void)?
    var onDragStateChange: ((Bool) -> Void)?
    var onClick: (() -> Void)?

    /// 点击空白处关闭面板。本视图在图标 cell 下层，点在图标上的事件
    /// 会被 cell 的 overlay 优先消费，不会传到这里。
    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.readGridPayload() != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let payload = sender.draggingPasteboard.readGridPayload() else { return false }
        onDrop?(payload)
        return true
    }
}
