// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

/// 枚举已安装应用。必须在后台线程调用（红线：主线程零磁盘 IO）。
enum AppScanner {
    /// 扫描根目录。
    static let rootPaths: [String] = [
        "/Applications",
        NSHomeDirectory() + "/Applications",
        "/System/Applications",
        "/System/Applications/Utilities",
    ]

    /// 扫描所有已安装应用，按名称排序。
    static func scan() -> [AppInfo] {
        let fm = FileManager.default
        var seen = Set<String>()
        var result: [AppInfo] = []

        for dir in rootPaths {
            guard let urls = try? fm.contentsOfDirectory(
                at: URL(fileURLWithPath: dir),
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in urls {
                if url.pathExtension == "app" {
                    append(url, to: &result, seen: &seen)
                } else if isDirectory(url) {
                    // 一层子目录（如 /Applications/Utilities）也要扫。
                    guard let children = try? fm.contentsOfDirectory(
                        at: url,
                        includingPropertiesForKeys: nil,
                        options: [.skipsHiddenFiles]
                    ) else { continue }
                    for child in children where child.pathExtension == "app" {
                        append(child, to: &result, seen: &seen)
                    }
                }
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    private static func append(_ url: URL, to result: inout [AppInfo], seen: inout Set<String>) {
        let path = url.path
        guard !seen.contains(path) else { return }
        seen.insert(path)

        let bundle = Bundle(url: url)
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let revision = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        result.append(AppInfo(name: name, path: path, bundleId: bundle?.bundleIdentifier, revision: revision))
    }
}

/// 监听应用安装/卸载，实时同步索引与布局。
/// 两路信号：
/// 1. NSWorkspace 挂载/卸载通知（DMG 挂载场景）；
/// 2. DispatchSource 监听 /Applications 与 ~/Applications 目录本身（拖入安装、Finder 删除），
///    目录写事件去抖 0.5s 后触发一次 onChange。重扫在后台线程，不违反主线程零 IO 红线。
@MainActor
final class AppLibraryMonitor {
    private let onChange: () -> Void
    /// deinit 不在主 actor 上，用 nonisolated(unsafe) 才能在析构里清理。
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    /// 目录监听的 source，只在 watchQueue 上创建/追加，deinit 里统一取消。
    nonisolated(unsafe) private var dirSources: [DispatchSourceFileSystemObject] = []
    /// 去抖任务，只在 watchQueue 上读写。
    nonisolated(unsafe) private var changeWorkItem: DispatchWorkItem?
    private let watchQueue = DispatchQueue(label: "lgrid.applications.watch")

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange() }
            }
            observers.append(token)
        }
        let home = NSHomeDirectory()
        for path in ["/Applications", home + "/Applications"] {
            watchQueue.async { [weak self] in self?.watchDirectory(path) }
        }
    }

    deinit {
        let center = NSWorkspace.shared.notificationCenter
        for token in observers {
            center.removeObserver(token)
        }
        changeWorkItem?.cancel()
        for source in dirSources {
            source.cancel()
        }
    }

    /// 用 O_EVTONLY 打开目录并监听写/改名/删除事件。fd 由 cancel handler 关闭。
    /// 必须在 watchQueue 上调用（只触碰 nonisolated(unsafe) 状态，故可脱离主 actor）。
    nonisolated private func watchDirectory(_ path: String) {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return } // 目录不存在（如 ~/Applications）就跳过
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: watchQueue)
        source.setEventHandler { [weak self, weak source] in
            guard let self else { return }
            self.scheduleChange()
            // 目录本身被替换/删除（极少见）：旧 fd 已失效，稍后重挂监听。
            if let source, !source.data.isDisjoint(with: [.rename, .delete]) {
                source.cancel()
                self.watchQueue.asyncAfter(deadline: .now() + 1) { [weak self] in
                    self?.watchDirectory(path)
                }
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        dirSources.append(source)
        source.resume()
    }

    /// 安装/删除一个 app 会产生一串目录事件，去抖合并成一次重扫。
    /// 必须在 watchQueue 上调用（只触碰 nonisolated(unsafe) 状态，故可脱离主 actor）。
    nonisolated private func scheduleChange() {
        changeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.onChange() }
            }
        }
        changeWorkItem = item
        watchQueue.asyncAfter(deadline: .now() + 0.5, execute: item)
    }
}
