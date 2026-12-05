// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CryptoKit
import Foundation

/// NSImage 不是 Sendable，用盒子跨并发边界传递。
struct IconImage: @unchecked Sendable {
    let value: NSImage
}

/// 图标缓存：内存 NSCache + 磁盘 PNG 双层。
///
/// 红线：主线程零磁盘 IO；图标按需加载，走缓存而不是主线程同步取图标。跟手翻页需要同时渲染
/// 相邻三页，所以这三页的 cell 都会触发加载（不只是屏幕上可见的那一页）。
final class IconCache: @unchecked Sendable {
    static let shared = IconCache()

    /// 统一渲染尺寸（点）：缓存键不再随网格图标大小变化，改行数/列数时可复用已加载的图标。
    /// 光栅化尺寸。屏幕上最大 78pt（@2x = 156px），192px 略有富余；
    /// 160pt@2x（410KB/张）明显浪费——内存和磁盘都降到约 1/3。
    static let renderSize: CGFloat = 96
    /// 位图倍率固定 2x：后台队列不该去碰 NSScreen，Retina 上 160pt 显示为 320px。
    static let renderScale: CGFloat = 2
    /// 磁盘缓存的保留期。命中会刷新 mtime，超过这个天数没被用过的 PNG 就清掉——
    /// 缓存键含修订号，应用每升级一次就多一批永远不会再命中的文件。
    static let diskCacheRetention: TimeInterval = 30 * 24 * 60 * 60

    private let memory = NSCache<NSString, NSImage>()
    /// 串行队列，避免并发调用 NSWorkspace 取图标。
    private let io = DispatchQueue(label: "dev.lgrid.icon-cache", qos: .userInitiated)
    private let diskDirectory: URL
    private let fileManager = FileManager.default

    init() {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("L-Grid/Icons", isDirectory: true)
        try? fileManager.createDirectory(at: caches, withIntermediateDirectories: true)
        diskDirectory = caches
        memory.countLimit = 512
        // 一张 160pt × 2x 的位图约 410KB，512 个约 210MB。这个上限只是兜底（以前 setObject 不带 cost，
        // 它从不生效），要明显高于 countLimit 对应的量，否则翻页时内存缓存被提前淘汰会闪占位块。
        memory.totalCostLimit = 256 * 1024 * 1024
        io.async { self.pruneDiskCache() }
    }

    /// 内存命中时同步返回，供拖拽预览等即时场景使用。
    func cachedIcon(for path: String, revision: Double = 0, size: CGFloat = IconCache.renderSize) -> NSImage? {
        memory.object(forKey: cacheKey(path: path, revision: revision, size: size) as NSString)
    }

    /// 异步加载图标：内存 → 磁盘 → NSWorkspace 渲染并回写磁盘。
    func loadIcon(for path: String, revision: Double = 0, size: CGFloat = IconCache.renderSize) async -> NSImage? {
        let key = cacheKey(path: path, revision: revision, size: size)
        if let hit = memory.object(forKey: key as NSString) { return hit }

        let boxed: IconImage? = await withCheckedContinuation { continuation in
            io.async {
                let image = self.loadSynchronously(path: path, size: size, key: key)
                continuation.resume(returning: image.map { IconImage(value: $0) })
            }
        }
        guard let boxed else { return nil }
        // cost 按位图字节数算，NSCache 的 totalCostLimit 才有意义
        memory.setObject(boxed.value, forKey: key as NSString, cost: Self.cost(of: boxed.value))
        return boxed.value
    }

    // MARK: - 内部

    private func loadSynchronously(path: String, size: CGFloat, key: String) -> NSImage? {
        let disk = diskDirectory.appendingPathComponent("\(key).png")
        if let data = try? Data(contentsOf: disk), let image = NSImage(data: data) {
            // 磁盘上存的是固定 160pt × 2x 的位图，只需把点尺寸改回渲染尺寸，不必再缩放一次
            image.size = NSSize(width: size, height: size)
            touch(disk)
            return image
        }
        let source = NSWorkspace.shared.icon(forFile: path)
        // 缩放失败就直接用原图，顶多不进磁盘缓存，不能没有图标
        guard let rendered = Self.rasterize(source, size: size, scale: Self.renderScale) else { return source }
        if let png = rendered.pngData {
            try? png.write(to: disk, options: .atomic)
        }
        return rendered
    }

    /// 把图标画成固定像素尺寸的位图。不依赖 NSGraphicsContext.current，也不是 NSImage.lockFocus——
    /// 那是主线程 AppKit 绘制路径，在后台队列里用不合适。
    static func rasterize(_ image: NSImage, size: CGFloat, scale: CGFloat) -> NSImage? {
        let pixels = Int((size * scale).rounded())
        guard pixels > 0, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        guard let context = CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }

        let side = CGFloat(pixels)
        context.interpolationQuality = CGInterpolationQuality.high
        context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let output = context.makeImage() else { return nil }
        let result = NSImage(size: NSSize(width: size, height: size))
        result.addRepresentation(NSBitmapImageRep(cgImage: output))
        return result
    }

    /// 位图占用的字节数，作为 NSCache 的 cost。
    static func cost(of image: NSImage) -> Int {
        image.representations.reduce(0) { $0 + $1.pixelsWide * $1.pixelsHigh * 4 }
    }

    /// 命中时刷新 mtime，磁盘清理靠它区分"还在用"和"已被新修订号取代"。
    private func touch(_ url: URL) {
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    /// 启动后在 io 队列上跑一次：删掉超过保留期没被用过的 PNG。
    private func pruneDiskCache() {
        let cutoff = Date().addingTimeInterval(-Self.diskCacheRetention)
        guard let files = try? fileManager.contentsOfDirectory(
            at: diskDirectory, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        for file in files where file.pathExtension == "png" {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < cutoff {
                try? fileManager.removeItem(at: file)
            }
        }
    }

    /// 缓存键含路径与修订号：应用升级后图标变化能自动失效。
    /// 只吃内存里的值，不在主线程做磁盘 IO。
    private func cacheKey(path: String, revision: Double, size: CGFloat) -> String {
        let raw = "\(path)#\(Int(revision))#\(Int(size))"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

private extension NSImage {
    /// 写磁盘用的 PNG 数据。
    var pngData: Data? {
        guard let cgImage = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    }
}
