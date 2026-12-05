// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

/// 布局持久化。任何变更立即落盘（红线）；正式路径用后台队列写，避免主线程磁盘 IO。
final class LayoutStore: @unchecked Sendable {
    private static let logger = Logger(subsystem: "dev.lgrid.app", category: "layout-store")

    private let fileURL: URL
    /// 串行写队列。`load()` 也走这条队列，保证读到的是最后一次 save 之后的内容。
    private let io = DispatchQueue(label: "dev.lgrid.layout-store", qos: .utility)

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let dir = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("L-Grid", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let newLayout = dir.appendingPathComponent("layout.json")
            // 从 L-Launchpad 时代的目录迁移一次布局，改完名字不丢分组。
            if !FileManager.default.fileExists(atPath: newLayout.path) {
                let legacyLayout = FileManager.default
                    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("L-Launchpad", isDirectory: true)
                    .appendingPathComponent("layout.json")
                if FileManager.default.fileExists(atPath: legacyLayout.path) {
                    try? FileManager.default.copyItem(at: legacyLayout, to: newLayout)
                }
            }
            self.fileURL = newLayout
        }
    }

    /// 同步读取布局；v1 文件自动迁移成单页布局。测试和需要立即读回的场景用。
    /// 生产路径别调它：会阻塞调用线程，还要排队等写队列。
    func load() -> Layout {
        io.sync { read() }
    }

    /// 异步读取布局。生产路径用这个（红线：主线程零磁盘 IO）。
    func loadAsync() async -> Layout {
        await withCheckedContinuation { continuation in
            io.async { continuation.resume(returning: self.read()) }
        }
    }

    private func read() -> Layout {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return Layout() }
        guard let data = try? Data(contentsOf: fileURL) else { return moveUnreadableFileAside() }
        guard var layout = try? JSONDecoder().decode(Layout.self, from: data) else { return moveUnreadableFileAside() }

        if layout.version < Layout.currentVersion {
            layout = LayoutMutations.migrate(layout)
        }
        return layout
    }

    /// 布局文件存在却读不出来（损坏 / 不是合法 JSON）时，把它改名挪到旁边，再从空布局开始。
    ///
    /// 不能当成"没有布局文件"：那样之后任何一次保存都会用"空布局 + 自动排列"覆盖原文件，
    /// 用户的手工分组和排序就彻底找不回来了。挪走而不是原地留着，是因为下次保存会直接覆盖同名文件；
    /// 改名后的文件还在同一目录里，可以手工恢复。
    private func moveUnreadableFileAside() -> Layout {
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = fileURL.deletingPathExtension().appendingPathExtension("corrupt-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: fileURL, to: aside)
            Self.logger.error("布局文件无法解析，已挪到 \(aside.path, privacy: .public)")
        } catch {
            Self.logger.error("布局文件无法解析，且挪不走：\(error.localizedDescription, privacy: .public)")
        }
        return Layout()
    }

    /// 原子写入，避免中途崩溃损坏布局文件。同步版本供测试和需要立即读回的场景使用。
    func save(_ layout: Layout) {
        guard let data = payloadData(layout) else { return }
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            Self.logger.error("布局写盘失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    /// 后台写盘。编码仍在调用线程完成，布局模型不跨线程。
    func saveInBackground(_ layout: Layout) {
        guard let data = payloadData(layout) else { return }
        io.async {
            do {
                try data.write(to: self.fileURL, options: .atomic)
            } catch {
                // 写盘失败不能悄悄吞掉：布局只存在内存里，下次启动就回到旧状态
                Self.logger.error("布局后台写盘失败：\(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func payloadData(_ layout: Layout) -> Data? {
        var payload = layout
        payload.version = Layout.currentVersion
        payload.orderedPaths = []
        do {
            return try JSONEncoder().encode(payload)
        } catch {
            Self.logger.error("布局编码失败：\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// 导出布局备份（JSON 文本）。
    func exportData(_ layout: Layout) throws -> Data {
        var payload = layout
        payload.version = Layout.currentVersion
        payload.orderedPaths = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    /// 从备份文本导入布局。
    func importData(_ data: Data) throws -> Layout {
        let layout = try JSONDecoder().decode(Layout.self, from: data)
        return layout.version < Layout.currentVersion ? LayoutMutations.migrate(layout) : layout
    }

    /// 布局文件所在目录（导出备份的默认位置）。
    var directoryURL: URL { fileURL.deletingLastPathComponent() }
}
