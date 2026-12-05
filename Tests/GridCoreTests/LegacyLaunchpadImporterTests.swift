// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import GridCore

/// 旧启动台布局数据库导入。
struct LegacyLaunchpadImporterTests {

    /// 真机上的旧启动台样例数据库；文件不在时相关用例跳过。
    private static let sampleDatabasePath = "/private/var/folders/09/zbk5sbxj5ws0_pdmzsrzmphm0000gn/0/com.apple.dock.launchpad/db/db"

    @Test("默认数据库位置：只返回存在的文件且不重复")
    func defaultLocationsAreExistingAndUnique() {
        let locations = LegacyLaunchpadImporter.defaultDatabaseLocations()
        let paths = locations.map(\.standardizedFileURL.path)
        #expect(paths.count == Set(paths).count)
        for url in locations {
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test("导入非启动台数据库抛出 notALaunchpadDatabase")
    func rejectsNonDatabaseFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("legacy-launchpad-\(UUID().uuidString).db")
        try "this is not a sqlite database".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(throws: LegacyLaunchpadImporter.ImportError.self) {
            _ = try LegacyLaunchpadImporter.importLayout(from: url)
        }

        do {
            _ = try LegacyLaunchpadImporter.importLayout(from: url)
            Issue.record("应当抛出导入错误")
        } catch let error as LegacyLaunchpadImporter.ImportError {
            guard case .notALaunchpadDatabase = error else {
                Issue.record("错误类型不是 notALaunchpadDatabase：\(error)")
                return
            }
        }
    }

    @Test("导入不存在的文件抛出 cannotOpen")
    func rejectsMissingFile() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString).db")

        #expect(throws: LegacyLaunchpadImporter.ImportError.self) {
            _ = try LegacyLaunchpadImporter.importLayout(from: url)
        }
    }

    @Test("导入本机样例数据库：分页、app 数量、无重复、文件夹非空")
    func importsSampleDatabase() throws {
        try #require(FileManager.default.fileExists(atPath: Self.sampleDatabasePath),
                    "本机没有旧启动台样例数据库，跳过该用例")

        let layout = try LegacyLaunchpadImporter.importLayout(from: URL(fileURLWithPath: Self.sampleDatabasePath))

        #expect(!layout.pages.isEmpty)
        for page in layout.pages {
            #expect(page.items.count <= LegacyLaunchpadImporter.pageCapacity)
        }

        let paths = layout.allItems.flatMap(\.appPaths)
        #expect(!paths.isEmpty)
        #expect(paths.count == Set(paths).count)

        for item in layout.allItems {
            if case .folder(let folder) = item {
                #expect(!folder.appPaths.isEmpty)
            }
        }
    }
}
