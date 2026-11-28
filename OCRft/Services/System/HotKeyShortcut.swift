import AppKit
import Carbon.HIToolbox
import Foundation

/// グローバルホットキーで使用する修飾キーの組み合わせを表すビットマスク型
struct HotKeyModifiers: OptionSet, Codable, Hashable, Sendable {
    /// 修飾キーのビット値
    let rawValue: UInt32

    /// Control（⌃）修飾キー
    static let control = HotKeyModifiers(rawValue: 1 << 0)
    /// Option（⌥）修飾キー
    static let option = HotKeyModifiers(rawValue: 1 << 1)
    /// Shift（⇧）修飾キー
    static let shift = HotKeyModifiers(rawValue: 1 << 2)
    /// Command（⌘）修飾キー
    static let command = HotKeyModifiers(rawValue: 1 << 3)

    /// rawValue から修飾キーセットを初期化する
    /// - Parameter rawValue: ビット表現の整数値
    init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// AppKit の NSEvent.ModifierFlags からホットキー用修飾キーのみを抽出して初期化する
    /// - Parameter eventModifierFlags: NSEvent から取得した修飾キーフラグ
    init(eventModifierFlags: NSEvent.ModifierFlags) {
        let normalized = eventModifierFlags.intersection(.deviceIndependentFlagsMask)
        var result: HotKeyModifiers = []
        if normalized.contains(.control) {
            result.insert(.control)
        }
        if normalized.contains(.option) {
            result.insert(.option)
        }
        if normalized.contains(.shift) {
            result.insert(.shift)
        }
        if normalized.contains(.command) {
            result.insert(.command)
        }
        self = result
    }

    /// Carbon（RegisterEventHotKey）用の修飾キーフラグへ変換した値を返す
    /// - Returns: Carbon の修飾キーマスク
    var carbonFlags: UInt32 {
        var flags: UInt32 = 0
        if contains(.control) {
            flags |= UInt32(controlKey)
        }
        if contains(.option) {
            flags |= UInt32(optionKey)
        }
        if contains(.shift) {
            flags |= UInt32(shiftKey)
        }
        if contains(.command) {
            flags |= UInt32(cmdKey)
        }
        return flags
    }

    /// AppKit の NSEvent.ModifierFlags へ変換した値を返す
    /// - Returns: 対応する NSEvent.ModifierFlags
    var eventModifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.control) {
            flags.insert(.control)
        }
        if contains(.option) {
            flags.insert(.option)
        }
        if contains(.shift) {
            flags.insert(.shift)
        }
        if contains(.command) {
            flags.insert(.command)
        }
        return flags
    }

    /// 誤爆防止のために必須となる主要修飾キー（⌘・⌥・⌃）のいずれかを含むかを返す
    /// - Returns: Command / Option / Control のいずれかを含む場合は true
    var hasRequiredPrimaryModifier: Bool {
        !intersection([.command, .option, .control]).isEmpty
    }

    /// macOS 標準の表示順（⌃⌥⇧⌘）で修飾記号文字列を生成して返す
    /// - Returns: 修飾キー記号の連結文字列
    var displaySymbols: String {
        var symbols = ""
        if contains(.control) {
            symbols += "⌃"
        }
        if contains(.option) {
            symbols += "⌥"
        }
        if contains(.shift) {
            symbols += "⇧"
        }
        if contains(.command) {
            symbols += "⌘"
        }
        return symbols
    }
}

/// グローバルショートカットのキーコードと修飾キーを表す値型モデル
struct HotKeyShortcut: Codable, Equatable, Hashable, Sendable {
    /// ショートカット入力のバリデーションエラー種別
    enum ValidationError: Error, Equatable, LocalizedError {
        /// 修飾キー単体の押下（通常キーが押されていない）
        case modifierOnlyKey
        /// 必須修飾キー（⌘・⌥・⌃）がいずれも含まれていない
        case missingPrimaryModifier

        /// ローカライズ文字列解決用のキーを返す
        /// - Returns: `Localizable.strings` のキー文字列
        var localizationKey: String {
            switch self {
            case .modifierOnlyKey:
                return "settings.hotkey.error.modifier_only"
            case .missingPrimaryModifier:
                return "settings.hotkey.error.missing_primary_modifier"
            }
        }

        /// ユーザーに表示する日本語エラーメッセージ
        /// - Returns: バリデーションエラーの説明文字列
        var errorDescription: String? {
            switch self {
            case .modifierOnlyKey:
                return "修飾キー以外のキーもあわせて押してください。"
            case .missingPrimaryModifier:
                return "誤動作防止のため、⌘・⌥・⌃ のいずれか 1 つ以上の修飾キーと組み合わせてください。"
            }
        }
    }

    /// 既定のグローバルショートカット（⌥⇧O）
    static let defaultShortcut = HotKeyShortcut(
        keyCode: UInt32(kVK_ANSI_O),
        modifiers: [.option, .shift]
    )

    /// Carbon 仮想キーコード（HIToolbox の kVK_* 定数に対応）
    let keyCode: UInt32
    /// 修飾キーの組み合わせ
    let modifiers: HotKeyModifiers

    /// HotKeyShortcut を初期化する
    /// - Parameter keyCode: Carbon 仮想キーコード
    /// - Parameter modifiers: 修飾キーの組み合わせ
    init(keyCode: UInt32, modifiers: HotKeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// 入力されたキーコードと修飾キーがグローバルショートカットとして妥当か検証する
    /// - Parameter keyCode: 検証対象の Carbon 仮想キーコード
    /// - Parameter modifiers: 検証対象の修飾キーセット
    /// - Returns: 妥当な場合は HotKeyShortcut、無効な場合は ValidationError
    static func validate(
        keyCode: UInt32,
        modifiers: HotKeyModifiers
    ) -> Result<HotKeyShortcut, ValidationError> {
        if isModifierOnlyKeyCode(keyCode) {
            return .failure(.modifierOnlyKey)
        }
        guard modifiers.hasRequiredPrimaryModifier else {
            return .failure(.missingPrimaryModifier)
        }
        return .success(HotKeyShortcut(keyCode: keyCode, modifiers: modifiers))
    }

    /// 指定キーコードが修飾キー自体（Command / Shift / Option / Control / CapsLock / Fn）かどうかを判定する
    /// - Parameter keyCode: 判定対象の仮想キーコード
    /// - Returns: 修飾キー単体であれば true
    static func isModifierOnlyKeyCode(_ keyCode: UInt32) -> Bool {
        let modifierKeyCodes: Set<UInt32> = [
            UInt32(kVK_Command),
            UInt32(kVK_RightCommand),
            UInt32(kVK_Shift),
            UInt32(kVK_RightShift),
            UInt32(kVK_Option),
            UInt32(kVK_RightOption),
            UInt32(kVK_Control),
            UInt32(kVK_RightControl),
            UInt32(kVK_CapsLock),
            UInt32(kVK_Function)
        ]
        return modifierKeyCodes.contains(keyCode)
    }

    /// 指定キーコードが Escape キーかどうかを判定する
    /// - Parameter keyCode: 判定対象の仮想キーコード
    /// - Returns: Escape キーであれば true
    static func isEscapeKeyCode(_ keyCode: UInt32) -> Bool {
        keyCode == UInt32(kVK_Escape)
    }

    /// 指定キーコードが Delete または Forward Delete キーかどうかを判定する
    /// - Parameter keyCode: 判定対象の仮想キーコード
    /// - Returns: Delete / Forward Delete キーであれば true
    static func isDeleteKeyCode(_ keyCode: UInt32) -> Bool {
        keyCode == UInt32(kVK_Delete) || keyCode == UInt32(kVK_ForwardDelete)
    }

    /// 仮想キーコードに対応する表示用キー名を返す
    /// - Returns: 人間が判読できるキー名文字列（例: "O", "Space", "F5"）
    var keyDisplayName: String {
        Self.keyDisplayName(for: keyCode)
    }

    /// 修飾記号とキー名を連結した表示用文字列（例: "⌥⇧O"）を返す
    /// - Returns: 画面表示用のショートカット文字列
    var displayString: String {
        modifiers.displaySymbols + keyDisplayName
    }

    /// 仮想キーコードから UI 表示用のキー名へ変換する
    /// - Parameter keyCode: Carbon 仮想キーコード
    /// - Returns: 表示用のキー名文字列
    static func keyDisplayName(for keyCode: UInt32) -> String {
        if let mapped = keyDisplayMap[keyCode] {
            return mapped
        }
        return "Key(\(keyCode))"
    }

    /// Carbon 仮想キーコードと表示用キー名の対応テーブル
    private static let keyDisplayMap: [UInt32: String] = [
        // 英字キー
        UInt32(kVK_ANSI_A): "A",
        UInt32(kVK_ANSI_B): "B",
        UInt32(kVK_ANSI_C): "C",
        UInt32(kVK_ANSI_D): "D",
        UInt32(kVK_ANSI_E): "E",
        UInt32(kVK_ANSI_F): "F",
        UInt32(kVK_ANSI_G): "G",
        UInt32(kVK_ANSI_H): "H",
        UInt32(kVK_ANSI_I): "I",
        UInt32(kVK_ANSI_J): "J",
        UInt32(kVK_ANSI_K): "K",
        UInt32(kVK_ANSI_L): "L",
        UInt32(kVK_ANSI_M): "M",
        UInt32(kVK_ANSI_N): "N",
        UInt32(kVK_ANSI_O): "O",
        UInt32(kVK_ANSI_P): "P",
        UInt32(kVK_ANSI_Q): "Q",
        UInt32(kVK_ANSI_R): "R",
        UInt32(kVK_ANSI_S): "S",
        UInt32(kVK_ANSI_T): "T",
        UInt32(kVK_ANSI_U): "U",
        UInt32(kVK_ANSI_V): "V",
        UInt32(kVK_ANSI_W): "W",
        UInt32(kVK_ANSI_X): "X",
        UInt32(kVK_ANSI_Y): "Y",
        UInt32(kVK_ANSI_Z): "Z",
        // 数字キー
        UInt32(kVK_ANSI_0): "0",
        UInt32(kVK_ANSI_1): "1",
        UInt32(kVK_ANSI_2): "2",
        UInt32(kVK_ANSI_3): "3",
        UInt32(kVK_ANSI_4): "4",
        UInt32(kVK_ANSI_5): "5",
        UInt32(kVK_ANSI_6): "6",
        UInt32(kVK_ANSI_7): "7",
        UInt32(kVK_ANSI_8): "8",
        UInt32(kVK_ANSI_9): "9",
        // 記号キー
        UInt32(kVK_ANSI_Minus): "-",
        UInt32(kVK_ANSI_Equal): "=",
        UInt32(kVK_ANSI_LeftBracket): "[",
        UInt32(kVK_ANSI_RightBracket): "]",
        UInt32(kVK_ANSI_Backslash): "\\",
        UInt32(kVK_ANSI_Semicolon): ";",
        UInt32(kVK_ANSI_Quote): "'",
        UInt32(kVK_ANSI_Comma): ",",
        UInt32(kVK_ANSI_Period): ".",
        UInt32(kVK_ANSI_Slash): "/",
        UInt32(kVK_ANSI_Grave): "`",
        // JIS 専用キー
        UInt32(kVK_JIS_Yen): "¥",
        UInt32(kVK_JIS_Underscore): "_",
        UInt32(kVK_JIS_Eisu): "英数",
        UInt32(kVK_JIS_Kana): "かな",
        // 特殊・制御キー
        UInt32(kVK_Space): "Space",
        UInt32(kVK_Return): "⏎",
        UInt32(kVK_Tab): "⇥",
        UInt32(kVK_Delete): "⌫",
        UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_Escape): "⎋",
        UInt32(kVK_Home): "↖",
        UInt32(kVK_End): "↘",
        UInt32(kVK_PageUp): "⇞",
        UInt32(kVK_PageDown): "⇟",
        UInt32(kVK_LeftArrow): "←",
        UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑",
        UInt32(kVK_DownArrow): "↓",
        // ファンクションキー
        UInt32(kVK_F1): "F1",
        UInt32(kVK_F2): "F2",
        UInt32(kVK_F3): "F3",
        UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5",
        UInt32(kVK_F6): "F6",
        UInt32(kVK_F7): "F7",
        UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9",
        UInt32(kVK_F10): "F10",
        UInt32(kVK_F11): "F11",
        UInt32(kVK_F12): "F12",
        UInt32(kVK_F13): "F13",
        UInt32(kVK_F14): "F14",
        UInt32(kVK_F15): "F15",
        UInt32(kVK_F16): "F16",
        UInt32(kVK_F17): "F17",
        UInt32(kVK_F18): "F18",
        UInt32(kVK_F19): "F19",
        UInt32(kVK_F20): "F20",
        // テンキー
        UInt32(kVK_ANSI_Keypad0): "Num0",
        UInt32(kVK_ANSI_Keypad1): "Num1",
        UInt32(kVK_ANSI_Keypad2): "Num2",
        UInt32(kVK_ANSI_Keypad3): "Num3",
        UInt32(kVK_ANSI_Keypad4): "Num4",
        UInt32(kVK_ANSI_Keypad5): "Num5",
        UInt32(kVK_ANSI_Keypad6): "Num6",
        UInt32(kVK_ANSI_Keypad7): "Num7",
        UInt32(kVK_ANSI_Keypad8): "Num8",
        UInt32(kVK_ANSI_Keypad9): "Num9",
        UInt32(kVK_ANSI_KeypadEnter): "⌤",
        UInt32(kVK_ANSI_KeypadDecimal): "Num.",
        UInt32(kVK_ANSI_KeypadMultiply): "Num*",
        UInt32(kVK_ANSI_KeypadPlus): "Num+",
        UInt32(kVK_ANSI_KeypadMinus): "Num-",
        UInt32(kVK_ANSI_KeypadDivide): "Num/",
        UInt32(kVK_ANSI_KeypadEquals): "Num=",
        UInt32(kVK_ANSI_KeypadClear): "⌧"
    ]
}
