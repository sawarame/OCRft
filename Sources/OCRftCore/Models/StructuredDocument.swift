import Foundation

/// レイアウト解析で判定されたドキュメントの構造タイプを表す列挙型
public enum DocumentStructureType: String, Sendable, Equatable {
    /// 表構造を 1 つ以上含むドキュメント
    case table
    /// 見出しまたはリストを含む構造化ドキュメント（表なし）
    case document
    /// 通常の段落テキストのみで構成されたドキュメント
    case plain
}

/// 検出された構造のメタ情報を保持する構造体
public struct DetectionMetadata: Sendable, Equatable {
    /// 認識された総ブロック数
    public let blockCount: Int
    /// 行クラスタリング後の総行数
    public let lineCount: Int
    /// 検出された表の個数
    public let tableCount: Int
    /// 最初に検出された表の行数（表がない場合は nil）
    public let primaryTableRowCount: Int?
    /// 最初に検出された表の列数（表がない場合は nil）
    public let primaryTableColumnCount: Int?
    /// 検出された見出しの個数
    public let headingCount: Int
    /// 検出されたリスト項目の個数
    public let listItemCount: Int

    /// DetectionMetadata を初期化する
    /// - Parameter blockCount: 認識された総ブロック数
    /// - Parameter lineCount: 行クラスタリング後の総行数
    /// - Parameter tableCount: 検出された表の個数
    /// - Parameter primaryTableRowCount: 最初の表の行数
    /// - Parameter primaryTableColumnCount: 最初の表の列数
    /// - Parameter headingCount: 検出された見出し数
    /// - Parameter listItemCount: 検出されたリスト項目数
    /// - Returns: 初期化された DetectionMetadata インスタンス
    public init(
        blockCount: Int,
        lineCount: Int,
        tableCount: Int = 0,
        primaryTableRowCount: Int? = nil,
        primaryTableColumnCount: Int? = nil,
        headingCount: Int = 0,
        listItemCount: Int = 0
    ) {
        self.blockCount = blockCount
        self.lineCount = lineCount
        self.tableCount = tableCount
        self.primaryTableRowCount = primaryTableRowCount
        self.primaryTableColumnCount = primaryTableColumnCount
        self.headingCount = headingCount
        self.listItemCount = listItemCount
    }

    /// フッター表示用のステータスサマリー文字列を生成する
    /// - Returns: 例: `"Table 3×4"` や `"Text Blocks: 8"` などのサマリー文字列
    public var statusSummary: String {
        if blockCount == 0 {
            return "テキスト未検出"
        }
        if tableCount > 0, let rows = primaryTableRowCount, let columns = primaryTableColumnCount {
            if tableCount == 1 {
                return "Table \(rows)×\(columns)"
            }
            return "Tables: \(tableCount) (\(rows)×\(columns))"
        }
        return "Text Blocks: \(blockCount)"
    }
}

/// OCR とレイアウト解析の最終結果を保持する構造体
public struct StructuredDocument: Sendable, Equatable {
    /// 判定されたドキュメント構造タイプ
    public let structureType: DocumentStructureType
    /// Markdown 形式の生成結果
    public let markdown: String
    /// HTML 形式の生成結果
    public let html: String
    /// プレーンテキスト形式の生成結果
    public let plainText: String
    /// 行番号が付与された認識ブロック一覧
    public let blocks: [RecognizedBlock]
    /// 検出メタ情報
    public let metadata: DetectionMetadata

    /// StructuredDocument を初期化する
    /// - Parameter structureType: 検出された構造タイプ
    /// - Parameter markdown: Markdown 文字列
    /// - Parameter html: HTML 文字列
    /// - Parameter plainText: プレーンテキスト文字列
    /// - Parameter blocks: 行番号付与済みの認識ブロック一覧
    /// - Parameter metadata: 検出メタ情報
    /// - Returns: 初期化された StructuredDocument インスタンス
    public init(
        structureType: DocumentStructureType,
        markdown: String,
        html: String,
        plainText: String,
        blocks: [RecognizedBlock],
        metadata: DetectionMetadata
    ) {
        self.structureType = structureType
        self.markdown = markdown
        self.html = html
        self.plainText = plainText
        self.blocks = blocks
        self.metadata = metadata
    }

    /// 指定された出力フォーマットに対応する生成文字列を返す
    /// - Parameter format: 取得したい出力フォーマット
    /// - Returns: 該当フォーマットの文字列
    public func content(for format: OutputFormat) -> String {
        switch format {
        case .markdown:
            return markdown
        case .html:
            return html
        case .plainText:
            return plainText
        }
    }

    /// 認識テキストが 0 件の空ドキュメントを生成する
    /// - Returns: 空の StructuredDocument
    public static var empty: StructuredDocument {
        StructuredDocument(
            structureType: .plain,
            markdown: "",
            html: "",
            plainText: "",
            blocks: [],
            metadata: DetectionMetadata(blockCount: 0, lineCount: 0)
        )
    }
}
