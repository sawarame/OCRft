import CoreGraphics
import Foundation

/// Vision OCR で認識された 1 つのテキスト領域を表すモデル
public struct RecognizedBlock: Identifiable, Sendable, Equatable {
    /// ブロックを一意に識別する ID
    public let id: UUID
    /// 認識されたテキスト文字列
    public let text: String
    /// 左上原点に正規化されたバウンディングボックス（各成分 0.0〜1.0）
    public let boundingBox: CGRect
    /// 推定フォント高さ（正規化座標ベース）
    public let estimatedFontHeight: CGFloat
    /// 認識信頼度（0.0〜1.0）
    public let confidence: Float
    /// レイアウト解析によって割り当てられた行番号（0 始まり、未解析時は nil）
    public var lineIndex: Int?
    /// 認識テキスト内で太字（ボールド）と判定された文字インデックス範囲配列（0 始まり・昇順・重複なし）
    public let boldRanges: [Range<Int>]

    /// RecognizedBlock を初期化する
    /// - Parameter id: 一意識別子（デフォルトは新規 UUID）
    /// - Parameter text: 認識されたテキスト文字列
    /// - Parameter boundingBox: 左上原点に正規化されたバウンディングボックス（0.0〜1.0）
    /// - Parameter estimatedFontHeight: 推定フォント高さ（省略時は boundingBox.height を使用）
    /// - Parameter confidence: 認識信頼度（デフォルトは 1.0）
    /// - Parameter lineIndex: 割り当てられた行番号（デフォルトは nil）
    /// - Parameter boldRanges: 太字と判定された文字インデックス範囲配列（デフォルトは空配列）
    /// - Returns: 初期化された RecognizedBlock インスタンス
    public init(
        id: UUID = UUID(),
        text: String,
        boundingBox: CGRect,
        estimatedFontHeight: CGFloat? = nil,
        confidence: Float = 1.0,
        lineIndex: Int? = nil,
        boldRanges: [Range<Int>] = []
    ) {
        self.id = id
        self.text = text
        self.boundingBox = boundingBox
        self.estimatedFontHeight = estimatedFontHeight ?? boundingBox.height
        self.confidence = confidence
        self.lineIndex = lineIndex
        self.boldRanges = Self.normalizeBoldRanges(boldRanges, textLength: text.count)
    }

    /// 太字範囲配列をテキスト長内にクランプし、重複・隣接する範囲を昇順で統合する
    /// - Parameter ranges: 正規化対象の文字インデックス範囲配列
    /// - Parameter textLength: 対象テキストの文字数
    /// - Returns: クランプ・ソート・統合済みの文字インデックス範囲配列
    public static func normalizeBoldRanges(_ ranges: [Range<Int>], textLength: Int) -> [Range<Int>] {
        guard textLength > 0, !ranges.isEmpty else {
            return []
        }

        let clamped: [Range<Int>] = ranges.compactMap { range in
            let lower = max(0, min(range.lowerBound, textLength))
            let upper = max(0, min(range.upperBound, textLength))
            return lower < upper ? (lower..<upper) : nil
        }.sorted { lhs, rhs in
            if lhs.lowerBound != rhs.lowerBound {
                return lhs.lowerBound < rhs.lowerBound
            }
            return lhs.upperBound < rhs.upperBound
        }

        var merged: [Range<Int>] = []
        for range in clamped {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    /// バウンディングボックスの中心 Y 座標（左上原点）
    /// - Returns: 中心の Y 座標
    public var centerY: CGFloat { boundingBox.midY }

    /// バウンディングボックスの左端 X 座標
    /// - Returns: 最小の X 座標
    public var minX: CGFloat { boundingBox.minX }

    /// バウンディングボックスの右端 X 座標
    /// - Returns: 最大の X 座標
    public var maxX: CGFloat { boundingBox.maxX }

    /// バウンディングボックスの上端 Y 座標
    /// - Returns: 最小の Y 座標
    public var minY: CGFloat { boundingBox.minY }

    /// バウンディングボックスの下端 Y 座標
    /// - Returns: 最大の Y 座標
    public var maxY: CGFloat { boundingBox.maxY }
}
