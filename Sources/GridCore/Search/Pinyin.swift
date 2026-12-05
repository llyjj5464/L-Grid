// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// 中文/英文名转拼音。用系统自带 CoreFoundation 转写，不引入第三方词库。
enum Pinyin {
    /// 转写结果：全拼（无空格）与音节数组。
    static func transliterate(_ text: String) -> (full: String, syllables: [String]) {
        let ns = text as NSString
        guard let latin = ns.applyingTransform(.toLatin, reverse: false) else {
            let fallback = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            return (fallback.joined(), fallback)
        }
        let plain = (latin as NSString).applyingTransform(.stripDiacritics, reverse: false) ?? latin
        let syllables = plain
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { String($0).lowercased() }
        return (syllables.joined(), syllables)
    }

    /// 词首字母缩写："Visual Studio Code" → "vsc"。
    static func initials(of text: String) -> String {
        let words = text.split { !$0.isLetter && !$0.isNumber }
        return words.compactMap(\.first).map { String($0).lowercased() }.joined()
    }

    /// 驼峰/全大写缩写："VSCode"、"VS Code" → "vsc"。
    static func uppercaseInitials(of text: String) -> String {
        text.compactMap { $0.isUppercase ? String($0).lowercased() : nil }.joined()
    }
}
