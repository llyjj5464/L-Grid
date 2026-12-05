// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SQLite3

/// 导入 macOS 15 及更早版本遗留的启动台布局数据库。
///
/// 旧库结构（已在真机逆向验证）：
/// - `items`：全部布局节点。`type` 1=根 2=文件夹 3=页面 4=app，`parent_id` 指向父节点，`ordering` 是同级序号。
/// - `apps`：app 节点的标题、bundleid，以及指向 .app 的 bookmark。
/// - `groups`：文件夹标题（页面为 NULL）。
/// - `dbinfo`：`launchpad_root` 记录根节点的 rowid。
///
/// 旧库的分页与新网格密度不一致，导入时先把所有页面摊平成一条有序序列，再按 `pageCapacity` 重新分页。
enum LegacyLaunchpadImporter {

    /// 重新分页时每页的格子数（7 列 x 5 行）。
    static let pageCapacity = 35

    /// 导入失败的原因。
    enum ImportError: Error, LocalizedError {
        case cannotOpen(URL)
        case notALaunchpadDatabase(URL)
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .cannotOpen(let url):
                return "无法打开旧启动台数据库：\(url.path)"
            case .notALaunchpadDatabase(let url):
                return "不是旧启动台数据库：\(url.path)"
            case .unreadable(let reason):
                return "旧启动台数据库读取失败：\(reason)"
            }
        }
    }

    // MARK: - 导入

    /// 导入旧启动台布局数据库，失败抛出错误。
    static func importLayout(from url: URL) throws -> Layout {
        let database = try LegacyDatabase(url: url)
        defer { database.close() }

        let rootID = try database.launchpadRootID()
        let resolver = AppPathResolver()

        var items: [LayoutItem] = []
        var usedPaths = Set<String>()

        for pageID in try database.pageIDs(under: rootID) {
            for entry in try database.children(of: pageID) {
                switch entry.type {
                case LegacyItemType.app:
                    guard let path = resolver.resolve(bundleID: entry.bundleID, bookmark: entry.bookmark),
                          usedPaths.insert(path).inserted
                    else { continue }
                    items.append(.app(path: path))
                case LegacyItemType.folder:
                    guard let folder = try makeFolder(entry: entry, database: database, resolver: resolver, usedPaths: &usedPaths)
                    else { continue }
                    items.append(.folder(folder))
                default:
                    continue
                }
            }
        }

        return LayoutMutations.reflow(items, capacity: pageCapacity, in: Layout())
    }

    /// 组装文件夹：成员按旧库顺序排列，标题取自 `groups.title`。
    ///
    /// 成员既可能是文件夹的直接子 app，也可能挂在文件夹下的 holding page 里，两种形态都要收。
    private static func makeFolder(entry: LegacyEntry,
                                   database: LegacyDatabase,
                                   resolver: AppPathResolver,
                                   usedPaths: inout Set<String>) throws -> Folder? {
        var members: [String] = []
        for member in try database.members(of: entry.itemID) {
            guard let path = resolver.resolve(bundleID: member.bundleID, bookmark: member.bookmark),
                  usedPaths.insert(path).inserted
            else { continue }
            members.append(path)
        }
        // 空文件夹在网格上只是一个打不开的格子，没有意义。
        guard !members.isEmpty else { return nil }

        let title = database.folderTitle(itemID: entry.itemID)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Folder(title: title, appPaths: members)
    }

    // MARK: - 数据库位置

    /// 探测本机可能存在的旧启动台数据库位置（按可能性排序）。
    static func defaultDatabaseLocations() -> [URL] {
        let fileManager = FileManager.default
        var candidates: [URL] = []

        // 老版本 macOS：~/Library/Application Support/Dock/*.db
        let dockDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dock", isDirectory: true)
        if let entries = try? fileManager.contentsOfDirectory(at: dockDirectory,
                                                               includingPropertiesForKeys: nil,
                                                               options: [.skipsSubdirectoryDescendants]) {
            for entry in entries where entry.pathExtension.lowercased() == "db" {
                candidates.append(entry)
            }
        }

        // 现代 macOS：~/var/folders/<hash>/{0,T}/com.apple.dock.launchpad/db/db
        let perUserRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .deletingLastPathComponent()
        for bucket in ["0", "T"] {
            candidates.append(perUserRoot
                .appendingPathComponent(bucket, isDirectory: true)
                .appendingPathComponent("com.apple.dock.launchpad/db/db"))
        }

        var seen = Set<String>()
        var locations: [URL] = []
        for candidate in candidates {
            let path = candidate.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            guard fileManager.fileExists(atPath: path) else { continue }
            locations.append(candidate)
        }
        return locations
    }
}

// MARK: - 旧库读取

/// 旧库里的节点类型。
private enum LegacyItemType {
    static let folder: Int64 = 2
    static let page: Int64 = 3
    static let app: Int64 = 4
}

/// 一个旧库节点及其 app 信息。
private struct LegacyEntry {
    let itemID: Int64
    let type: Int64
    let bundleID: String?
    let bookmark: Data?
}

/// sqlite3 列值。
private enum SQLiteValue {
    case integer(Int64)
    case text(String)
    case blob(Data)
    case null

    var intValue: Int64? {
        switch self {
        case .integer(let value): return value
        case .text(let value): return Int64(value)
        default: return nil
        }
    }

    var textValue: String? {
        if case .text(let value) = self { return value }
        return nil
    }
}

/// 只读打开的旧启动台数据库。
private final class LegacyDatabase {
    /// 文件夹成员最多允许嵌套几层 holding page。
    private static let maxMemberDepth = 3

    let url: URL
    private var handle: OpaquePointer?

    init(url: URL) throws {
        self.url = url
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard status == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw LegacyLaunchpadImporter.ImportError.cannotOpen(url)
        }
        self.handle = handle
    }

    deinit {
        close()
    }

    func close() {
        if let handle {
            sqlite3_close(handle)
        }
        handle = nil
    }

    // MARK: 查询

    /// 校验是不是旧启动台数据库，并返回根节点 rowid。
    func launchpadRootID() throws -> Int64 {
        let tables = Set(try rows("SELECT name FROM sqlite_master WHERE type = 'table'")
            .compactMap { $0.first?.textValue })
        guard tables.contains("items"), tables.contains("apps"), tables.contains("dbinfo") else {
            throw LegacyLaunchpadImporter.ImportError.notALaunchpadDatabase(url)
        }
        let rootRows = try rows("SELECT value FROM dbinfo WHERE key = 'launchpad_root'")
        guard let raw = rootRows.first?.first?.textValue, let rootID = Int64(raw) else {
            throw LegacyLaunchpadImporter.ImportError.notALaunchpadDatabase(url)
        }
        return rootID
    }

    /// 根节点下的页面，按旧库顺序排列。
    func pageIDs(under rootID: Int64) throws -> [Int64] {
        try rows("SELECT rowid FROM items WHERE parent_id = ? AND type = ? ORDER BY ordering ASC, rowid ASC",
                 [rootID, LegacyItemType.page])
            .compactMap { $0.first?.intValue }
    }

    /// 某个节点下的直接子节点，按旧库顺序排列。
    func children(of parentID: Int64) throws -> [LegacyEntry] {
        try rows("""
            SELECT i.rowid, i.type, a.bundleid, a.bookmark
            FROM items i LEFT JOIN apps a ON a.item_id = i.rowid
            WHERE i.parent_id = ?
            ORDER BY i.ordering ASC, i.rowid ASC
            """, [parentID]).map(LegacyEntry.init(row:))
    }

    /// 文件夹成员：直接子 app，以及挂在 holding page 里的 app。
    func members(of folderID: Int64) throws -> [LegacyEntry] {
        var collected: [LegacyEntry] = []
        try collectMembers(under: folderID, depth: 0, into: &collected)
        return collected
    }

    /// 文件夹标题；旧库没有 `groups` 表时返回 nil。
    func folderTitle(itemID: Int64) -> String? {
        guard let result = try? rows("SELECT title FROM groups WHERE item_id = ?", [itemID]) else { return nil }
        return result.first?.first?.textValue
    }

    private func collectMembers(under parentID: Int64, depth: Int, into collected: inout [LegacyEntry]) throws {
        guard depth <= Self.maxMemberDepth else { return }
        for child in try children(of: parentID) {
            switch child.type {
            case LegacyItemType.app:
                collected.append(child)
            case LegacyItemType.page:
                try collectMembers(under: child.itemID, depth: depth + 1, into: &collected)
            default:
                continue
            }
        }
    }

    // MARK: 底层

    private func rows(_ sql: String, _ bindings: [Int64] = []) throws -> [[SQLiteValue]] {
        guard let handle else { throw LegacyLaunchpadImporter.ImportError.unreadable("数据库已关闭") }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            let code = sqlite3_errcode(handle)
            let message = errorMessage()
            sqlite3_finalize(statement)
            if code == SQLITE_NOTADB {
                throw LegacyLaunchpadImporter.ImportError.notALaunchpadDatabase(url)
            }
            throw LegacyLaunchpadImporter.ImportError.unreadable(message)
        }
        guard let statement else {
            throw LegacyLaunchpadImporter.ImportError.unreadable("无法准备语句：\(sql)")
        }
        defer { sqlite3_finalize(statement) }

        for (offset, value) in bindings.enumerated() {
            sqlite3_bind_int64(statement, Int32(offset + 1), value)
        }

        var result: [[SQLiteValue]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW {
                var row: [SQLiteValue] = []
                for index in 0..<sqlite3_column_count(statement) {
                    row.append(value(of: statement, at: index))
                }
                result.append(row)
            } else if step == SQLITE_DONE {
                break
            } else {
                let code = sqlite3_errcode(handle)
                let message = errorMessage()
                if code == SQLITE_NOTADB {
                    throw LegacyLaunchpadImporter.ImportError.notALaunchpadDatabase(url)
                }
                throw LegacyLaunchpadImporter.ImportError.unreadable(message)
            }
        }
        return result
    }

    private func value(of statement: OpaquePointer, at index: Int32) -> SQLiteValue {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER:
            return .integer(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT:
            return .integer(Int64(sqlite3_column_double(statement, index)))
        case SQLITE_TEXT:
            guard let text = sqlite3_column_text(statement, index) else { return .null }
            return .text(String(cString: text))
        case SQLITE_BLOB:
            let length = Int(sqlite3_column_bytes(statement, index))
            guard length > 0, let bytes = sqlite3_column_blob(statement, index) else { return .blob(Data()) }
            return .blob(Data(bytes: bytes, count: length))
        default:
            return .null
        }
    }

    private func errorMessage() -> String {
        guard let handle, let message = sqlite3_errmsg(handle) else { return "未知错误" }
        return String(cString: message)
    }
}

private extension LegacyEntry {
    init(row: [SQLiteValue]) {
        itemID = row.first?.intValue ?? 0
        type = row.count > 1 ? (row[1].intValue ?? 0) : 0
        bundleID = row.count > 2 ? row[2].textValue : nil
        bookmark = row.count > 3 ? LegacyEntry.bookmark(from: row[3]) : nil
    }

    static func bookmark(from value: SQLiteValue) -> Data? {
        if case .blob(let data) = value { return data.isEmpty ? nil : data }
        return nil
    }
}

// MARK: - app 路径解析

/// 把旧库里的 app 条目解析成磁盘上真实存在的 .app 路径。
private final class AppPathResolver {
    /// bundleid 回退时扫描的安装位置，含各位置下一层子目录。
    private static let searchRoots = [
        "/Applications",
        "~/Applications",
        "/System/Applications",
        "/System/Applications/Utilities"
    ]

    private let fileManager = FileManager.default
    /// bundleid -> .app 路径，按需构建。
    private var bundleIndex: [String: String]?

    /// 先用 bookmark 解析真实路径，失败再按 bundleid 在标准安装位置里找。
    func resolve(bundleID: String?, bookmark: Data?) -> String? {
        if let bookmark, let path = resolveBookmark(bookmark), isApp(at: path) {
            return normalize(path)
        }
        if let bundleID, !bundleID.isEmpty, let path = lookup(bundleID: bundleID) {
            return normalize(path)
        }
        return nil
    }

    /// 归一化路径：系统应用在旧书签里指向 Cryptex 挂载点
    /// （/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app），
    /// 而扫描器报的是 /System/Applications/Safari.app，不归一化会出现两个 Safari。
    private func normalize(_ path: String) -> String {
        guard let range = path.range(of: "/Cryptexes/App/") else { return path }
        return String(path[range.upperBound...])
    }

    private func resolveBookmark(_ data: Data) -> String? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data,
                                options: [.withoutUI],
                                relativeTo: nil,
                                bookmarkDataIsStale: &isStale),
              url.isFileURL
        else { return nil }
        let path = normalize(url.standardizedFileURL.path)
        return path.isEmpty ? nil : path
    }

    private func isApp(at path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else { return false }
        return isDirectory.boolValue
    }

    private func lookup(bundleID: String) -> String? {
        if bundleIndex == nil {
            bundleIndex = buildBundleIndex()
        }
        return bundleIndex?[bundleID]
    }

    private func buildBundleIndex() -> [String: String] {
        var index: [String: String] = [:]
        for root in Self.searchRoots {
            let rootURL = URL(fileURLWithPath: (root as NSString).expandingTildeInPath, isDirectory: true)
            for appURL in appBundles(in: rootURL) {
                guard let identifier = Bundle(url: appURL)?.bundleIdentifier, index[identifier] == nil else { continue }
                index[identifier] = appURL.path
            }
        }
        return index
    }

    /// 目录下的 .app，以及各一级子目录下的 .app。
    private func appBundles(in directory: URL) -> [URL] {
        guard let entries = try? fileManager.contentsOfDirectory(at: directory,
                                                                 includingPropertiesForKeys: nil,
                                                                 options: [.skipsSubdirectoryDescendants])
        else { return [] }

        var apps: [URL] = []
        for entry in entries {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: entry.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            if entry.pathExtension.lowercased() == "app" {
                apps.append(entry)
                continue
            }
            guard let children = try? fileManager.contentsOfDirectory(at: entry,
                                                                      includingPropertiesForKeys: nil,
                                                                      options: [.skipsSubdirectoryDescendants])
            else { continue }
            for child in children where child.pathExtension.lowercased() == "app" {
                apps.append(child)
            }
        }
        return apps
    }
}
