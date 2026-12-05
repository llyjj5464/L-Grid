// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon.HIToolbox

/// 全局快捷键呼出面板。
///
/// 用 Carbon `RegisterEventHotKey`（注册制，不是事件监听，无需任何权限，
/// 不属于「不做全局输入监听」红线限制的 monitor 类方案）。
@MainActor
final class HotKeyManager {
    /// 把 C 回调 userData 还原回闭包用的小盒子。
    private final class Box {
        let callback: () -> Void
        init(callback: @escaping () -> Void) { self.callback = callback }
    }

    private var onTrigger: () -> Void
    private var box: Box?
    private var hotKeyRef: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(onTrigger: @escaping () -> Void) {
        self.onTrigger = onTrigger
    }

    /// 按当前设置注册/注销。幂等：每次先注销旧的。
    func apply(enabled: Bool, keyCode: Int, modifiers: Int) {
        unregister()
        guard enabled else { return }
        let box = Box(callback: { [weak self] in self?.onTrigger() })
        self.box = box
        var eventType = EventTypeSpec(
            eventClass: UInt32(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var userData = Unmanaged.passUnretained(box).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated {
                    Unmanaged<Box>.fromOpaque(userData).takeUnretainedValue().callback()
                }
                return noErr
            },
            1, &eventType, userData, &handler
        )
        guard status == noErr else {
            self.box = nil
            handler = nil
            return
        }
        let hotKeyID = EventHotKeyID(
            signature: OSType(0x4C47484B), // "LGHK"
            id: 1
        )
        RegisterEventHotKey(
            UInt32(keyCode),
            Self.carbonModifiers(from: UInt(modifiers)),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        box = nil
    }

    /// NSEvent.ModifierFlags rawValue → Carbon 修饰键位。纯函数，单测覆盖。
    nonisolated static func carbonModifiers(from ns: UInt) -> UInt32 {
        var m: UInt32 = 0
        if ns & NSEvent.ModifierFlags.command.rawValue != 0 { m |= UInt32(cmdKey) }
        if ns & NSEvent.ModifierFlags.shift.rawValue != 0 { m |= UInt32(shiftKey) }
        if ns & NSEvent.ModifierFlags.option.rawValue != 0 { m |= UInt32(optionKey) }
        if ns & NSEvent.ModifierFlags.control.rawValue != 0 { m |= UInt32(controlKey) }
        return m
    }
}
