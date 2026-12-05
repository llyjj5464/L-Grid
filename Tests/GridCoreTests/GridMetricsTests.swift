// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Testing
@testable import GridCore

@Suite("网格尺寸")
struct GridMetricsTests {
    @Test("页容量等于列乘行")
    func capacityIsColumnsTimesRows() {
        let metrics = GridMetrics(available: CGSize(width: 1440, height: 800), columns: 7, rows: 5)
        #expect(metrics.capacity == 35)
    }

    @Test("不同屏幕与行数下图标都放得进格子")
    func iconFitsCell() {
        let sizes = [
            CGSize(width: 1280, height: 720),
            CGSize(width: 1728, height: 1000),
            CGSize(width: 2560, height: 1300),
        ]
        for size in sizes {
            for rows in 3...8 {
                let metrics = GridMetrics(available: size, columns: 7, rows: rows)
                #expect(metrics.iconSize <= metrics.cellWidth)
                #expect(metrics.iconSize + 26 <= metrics.cellHeight)
            }
        }
    }
}
