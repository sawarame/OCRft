import Foundation

/// OCR 解析結果の出力フォーマットを表す列挙型
public enum OutputFormat: String, CaseIterable, Identifiable, Sendable, Hashable {
    /// Markdown 形式
    case markdown
    /// HTML 形式
    case html
    /// プレーンテキスト形式
    case plainText

    /// Identifiable 準拠のための一意識別子
    /// - Returns: フォーマットの rawValue 文字列
    public var id: String { rawValue }

    /// UI セグメントに表示するラベル名
    /// - Returns: 表示用のフォーマット名
    public var displayName: String {
        switch self {
        case .markdown:
            return "Markdown"
        case .html:
            return "HTML"
        case .plainText:
            return "Text"
        }
    }
}
