// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

// 生成 Dock 图标：swift Scripts/make-icon.swift Resources/AppIcon.png
// 不依赖第三方工具，脚本本身用 CoreGraphics 画出 1024×1024 的 PNG。
//
// 设计：深夜蓝极光底板，五块磨砂玻璃拼出 L，保留应用网格的产品含义；
// 右下角的青色玻璃块作为视觉焦点，空位用微光点呼应完整网格。

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("无法创建图标画布")
}

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: red, green: green, blue: blue, alpha: alpha)
}

func drawGlow(center: CGPoint, radius: CGFloat, glowColor: CGColor) {
    let clear = glowColor.copy(alpha: 0)!
    guard let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [glowColor, clear] as CFArray,
        locations: [0, 1]
    ) else { return }
    context.drawRadialGradient(
        gradient,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: radius,
        options: []
    )
}

// MARK: - 极光底板

let inset: CGFloat = 72
let plateSide = size - inset * 2
let plate = CGRect(x: inset, y: inset, width: plateSide, height: plateSide)
let platePath = CGPath(roundedRect: plate, cornerWidth: 206, cornerHeight: 206, transform: nil)
context.saveGState()
context.addPath(platePath)
context.clip()

if let gradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0.12, 0.18, 0.38), color(0.025, 0.045, 0.13)] as CFArray,
    locations: [0, 1]
) {
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: plate.minX, y: plate.maxY),
        end: CGPoint(x: plate.maxX, y: plate.minY),
        options: []
    )
}

context.saveGState()
context.setBlendMode(.screen)
drawGlow(center: CGPoint(x: 250, y: 830), radius: 610, glowColor: color(0.08, 0.62, 0.74, 0.68))
drawGlow(center: CGPoint(x: 820, y: 240), radius: 590, glowColor: color(0.48, 0.16, 0.72, 0.72))
drawGlow(center: CGPoint(x: 790, y: 850), radius: 420, glowColor: color(0.16, 0.32, 0.92, 0.50))
context.restoreGState()

if let sheen = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(1, 1, 1, 0.16), color(1, 1, 1, 0)] as CFArray,
    locations: [0, 1]
) {
    context.drawLinearGradient(
        sheen,
        start: CGPoint(x: plate.midX, y: plate.maxY),
        end: CGPoint(x: plate.midX, y: plate.midY),
        options: []
    )
}
context.restoreGState()

context.addPath(platePath)
context.setStrokeColor(color(1, 1, 1, 0.24))
context.setLineWidth(3)
context.strokePath()

// MARK: - 玻璃方块

func drawGlassTile(rect: CGRect, colors: [CGColor]) {
    let radius: CGFloat = 50
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -14),
        blur: 28,
        color: color(0.005, 0.015, 0.07, 0.48)
    )
    context.addPath(path)
    context.setFillColor(colors[0])
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(path)
    context.clip()
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0, 1]) {
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }
    drawGlow(
        center: CGPoint(x: rect.minX + rect.width * 0.18, y: rect.maxY - 8),
        radius: rect.width * 0.9,
        glowColor: color(1, 1, 1, 0.34)
    )
    context.restoreGState()

    context.addPath(path)
    context.setStrokeColor(color(1, 1, 1, 0.62))
    context.setLineWidth(3)
    context.strokePath()

    let inner = CGPath(
        roundedRect: rect.insetBy(dx: 7, dy: 7),
        cornerWidth: radius - 7,
        cornerHeight: radius - 7,
        transform: nil
    )
    context.addPath(inner)
    context.setStrokeColor(color(1, 1, 1, 0.16))
    context.setLineWidth(1.5)
    context.strokePath()
}

let cell: CGFloat = 176
let gap: CGFloat = 48
let origin = (size - (cell * 3 + gap * 2)) / 2
let glass = [color(1, 1, 1, 0.92), color(0.73, 0.88, 0.98, 0.66)]
let accent = [color(0.52, 0.98, 0.94, 0.98), color(0.12, 0.65, 0.88, 0.84)]

for position in [(0, 2), (0, 1), (0, 0), (1, 0), (2, 0)] {
    let (column, row) = position
    let rect = CGRect(
        x: origin + CGFloat(column) * (cell + gap),
        y: origin + CGFloat(row) * (cell + gap),
        width: cell,
        height: cell
    )
    drawGlassTile(rect: rect, colors: position == (2, 0) ? accent : glass)
}

for position in [(1, 2), (2, 2), (1, 1), (2, 1)] {
    let (column, row) = position
    let center = CGPoint(
        x: origin + CGFloat(column) * (cell + gap) + cell / 2,
        y: origin + CGFloat(row) * (cell + gap) + cell / 2
    )
    context.addArc(center: center, radius: 13, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    context.setFillColor(color(1, 1, 1, 0.25))
    context.fillPath()
}

guard let image = context.makeImage() else {
    fatalError("无法生成图标位图")
}

// MARK: - 写出 PNG

let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Resources/AppIcon.png"
let url = URL(fileURLWithPath: outputPath)
guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("无法创建 PNG 输出")
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    fatalError("PNG 写出失败")
}
print("已生成 \(outputPath)")
