// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
import AppKit
import Carbon.HIToolbox
@testable import GridCore

@MainActor
struct HotKeyManagerTests {
    @Test func carbonModifierConversion() {
        let option = NSEvent.ModifierFlags.option.rawValue
        #expect(HotKeyManager.carbonModifiers(from: option) == UInt32(optionKey))
        let cmdShift = NSEvent.ModifierFlags.command.rawValue | NSEvent.ModifierFlags.shift.rawValue
        #expect(HotKeyManager.carbonModifiers(from: cmdShift) == UInt32(cmdKey | shiftKey))
        let all = option | cmdShift | NSEvent.ModifierFlags.control.rawValue
        #expect(HotKeyManager.carbonModifiers(from: all) == UInt32(optionKey | cmdKey | shiftKey | controlKey))
        #expect(HotKeyManager.carbonModifiers(from: 0) == 0)
        // 非 Carbon 键位（如 capsLock）不参与映射
        #expect(HotKeyManager.carbonModifiers(from: NSEvent.ModifierFlags.capsLock.rawValue) == 0)
    }

    @Test func displayFormatting() {
        #expect(
            SettingsState.display(
                modifiers: [.option],
                characters: " ",
                keyCode: 49
            ) == "⌥Space"
        )
        #expect(
            SettingsState.display(
                modifiers: [.command, .shift],
                characters: "a",
                keyCode: 0
            ) == "⇧⌘A"
        )
    }
}
