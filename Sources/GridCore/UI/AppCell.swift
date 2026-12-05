// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// 图标加载状态。当前工具链缺少 SwiftUI 宏插件，用 @StateObject 承载状态。
@MainActor
final class IconLoader: ObservableObject {
    @Published var image: NSImage?

    init(image: NSImage? = nil) {
        self.image = image
    }
}

/// 应用图标。异步加载（磁盘 + 内存双层缓存），加载完成前显示占位块。
@MainActor
struct AppIconView: View {
    let app: AppInfo
    let size: CGFloat

    @StateObject private var loader: IconLoader

    init(app: AppInfo, size: CGFloat) {
        self.app = app
        self.size = size
        // 命中内存缓存时直接同步出图，避免换页 / 重排时先闪一下占位块。
        _loader = StateObject(wrappedValue: IconLoader(
            image: IconCache.shared.cachedIcon(for: app.path,
                                               revision: app.revision,
                                               size: IconCache.renderSize)
        ))
    }

    var body: some View {
        Group {
            if let image = loader.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(.white.opacity(0.12))
                    .frame(width: size, height: size)
                    .overlay {
                        Image(systemName: "app")
                            .font(.system(size: size * 0.4))
                            .foregroundStyle(.white.opacity(0.35))
                    }
            }
        }
        .task(id: app.revision) {
            let renderSize = IconCache.renderSize
            if loader.image == nil {
                loader.image = IconCache.shared.cachedIcon(for: app.path, revision: app.revision, size: renderSize)
            }
            loader.image = await IconCache.shared.loadIcon(for: app.path, revision: app.revision, size: renderSize)
        }
    }
}

/// 单个应用格子。
struct AppCell: View {
    let app: AppInfo
    let iconSize: CGFloat
    var isHighlighted: Bool = false

    var body: some View {
        VStack(spacing: 6) {
            AppIconView(app: app, size: iconSize)
                .shadow(color: .black.opacity(0.28), radius: 8, y: 5)
            Text(app.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 2)
        }
        .frame(width: iconSize + 30, height: iconSize + 26)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(isHighlighted ? 0.9 : 0), lineWidth: 2)
        )
    }
}

/// 文件夹格子：3×3 缩略预览 + 标题。
struct FolderCell: View {
    let title: String
    let members: [AppInfo]
    let iconSize: CGFloat
    var isHighlighted: Bool = false

    var body: some View {
        VStack(spacing: 6) {
            FolderPreview(members: members, size: iconSize)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 2)
        }
        .frame(width: iconSize + 30, height: iconSize + 26)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(isHighlighted ? 0.9 : 0), lineWidth: 2)
        )
    }
}

/// 文件夹的 3×3 预览（与系统启动台一致）。
struct FolderPreview: View {
    let members: [AppInfo]
    let size: CGFloat

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        let icons = Array(members.prefix(9))
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(.white.opacity(0.04))
            .frame(width: size, height: size)
            .gridGlass(in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .shadow(color: .black.opacity(0.24), radius: 8, y: 5)
            .overlay {
                if icons.isEmpty {
                    Image(systemName: "folder")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.white.opacity(0.4))
                } else {
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(icons) { app in
                            AppIconView(app: app, size: (size - 12) / 3)
                        }
                    }
                    .padding(6)
                }
            }
    }
}

/// 把文件夹成员渲染成拖拽预览用的 NSImage。
enum FolderPreviewRenderer {
    static func image(members: [AppInfo], size: CGFloat) -> NSImage? {
        let icons = Array(members.prefix(9))
        guard !icons.isEmpty else { return nil }
        let side = (size - 12) / 3
        let canvas = NSImage(size: NSSize(width: size, height: size))
        canvas.lockFocus()
        NSColor.white.withAlphaComponent(0.15).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: size, height: size),
                     xRadius: size * 0.22, yRadius: size * 0.22).fill()
        for (index, app) in icons.enumerated() {
            let row = index / 3
            let col = index % 3
            let x = 6 + CGFloat(col) * (side + 3)
            let y = size - 6 - CGFloat(row) * (side + 3) - side
            if let icon = IconCache.shared.cachedIcon(for: app.path, revision: app.revision, size: IconCache.renderSize) {
                icon.draw(in: NSRect(x: x, y: y, width: side, height: side),
                          from: .zero, operation: .copy, fraction: 1)
            }
        }
        canvas.unlockFocus()
        return canvas
    }
}
