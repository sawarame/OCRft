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

    /// RecognizedBlock を初期化する
    /// - Parameter id: 一意識別子（デフォルトは新規 UUID）
    /// - Parameter text: 認識されたテキスト文字列
    /// - Parameter boundingBox: 左上原点に正規化されたバウンディングボックス（0.0〜1.0）
    /// - Parameter estimatedFontHeight: 推定フォント高さ（省略時は boundingBox.height を使用）
    /// - Parameter confidence: 認識信頼度（デフォルトは 1.0）
    /// - Parameter lineIndex: 割り当てられた行番号（デフォルトは nil）
    /// - Returns: 初期化された RecognizedBlock インスタンス
    public init(
        id: UUID = UUID(),
        text: String,
        boundingBox: CGRect,
        estimatedFontHeight: CGFloat? = nil,
        confidence: Float = 1.0,
        lineIndex: Int? = nil
    ) {
        self.id = id
        self.text = text
        self.boundingBox = boundingBox
        self.estimatedFontHeight = estimatedFontHeight ?? boundingBox.height
        self.confidence = confidence
        self.lineIndex = lineIndex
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
