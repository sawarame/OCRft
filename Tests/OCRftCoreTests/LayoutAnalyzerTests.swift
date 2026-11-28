import CoreGraphics
import Foundation
import Testing
@testable import OCRftCore

/// LayoutAnalyzer の行クラスタリング・表検出・見出し/リスト/段落・混在・エスケープを検証するテストスイート
@Suite("LayoutAnalyzer 構造化ロジック検証")
struct LayoutAnalyzerTests {
    /// テスト対象の解析インスタンス
    private let analyzer = LayoutAnalyzer()

    /// テスト用の RecognizedBlock を簡易生成するヘルパー関数
    /// - Parameter text: ブロックテキスト
    /// - Parameter x: 左端 X 座標
    /// - Parameter y: 上端 Y 座標
    /// - Parameter w: 幅
    /// - Parameter h: 高さ
    /// - Returns: 生成された RecognizedBlock
    private func makeBlock(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> RecognizedBlock {
        RecognizedBlock(
            text: text,
            boundingBox: CGRect(x: x, y: y, width: w, height: h),
            estimatedFontHeight: h
        )
    }

    /// 空入力および空白のみの入力に対して空の StructuredDocument が返ることを検証する
    @Test("空入力と空白のみの入力")
    func emptyInputReturnsEmptyDocument() {
        let emptyResult = analyzer.analyze([])
        #expect(emptyResult == .empty)
        #expect(emptyResult.structureType == .plain)
        #expect(emptyResult.metadata.statusSummary == "テキスト未検出")

        let whitespaceOnly = analyzer.analyze([
            makeBlock("   \n ", x: 0.1, y: 0.1, w: 0.2, h: 0.04)
        ])
        #expect(whitespaceOnly.blocks.isEmpty)
        #expect(whitespaceOnly.markdown.isEmpty)
    }

    /// centerY がボックス高さの 45% 以内の要素が同一行にクラスタリングされることを検証する
    @Test("行クラスタリングの 45% 閾値判定")
    func rowClusteringWithin45PercentThreshold() {
        // 高さ 0.04 の場合、45% は 0.018。centerY 差 0.012 は同一行、0.06 は別行になる
        let blocks = [
            makeBlock("右側", x: 0.50, y: 0.112, w: 0.15, h: 0.04),
            makeBlock("左側", x: 0.10, y: 0.100, w: 0.15, h: 0.04),
            makeBlock("2行目", x: 0.10, y: 0.170, w: 0.20, h: 0.04)
        ]

        let lines = analyzer.clusterIntoLines(blocks)
        #expect(lines.count == 2)
        #expect(lines[0].blocks.map(\.text) == ["左側", "右側"])
        #expect(lines[0].blocks.allSatisfy { $0.lineIndex == 0 })
        #expect(lines[1].blocks.map(\.text) == ["2行目"])
        #expect(lines[1].blocks.allSatisfy { $0.lineIndex == 1 })
    }

    /// 3 行 × 3 列のグリッドが表として検出され、Markdown・HTML・PlainText が正しく生成されることを検証する
    @Test("表構造の検出と Markdown / HTML / PlainText 生成")
    func detectsTableAndGeneratesFormats() {
        let blocks = [
            // ヘッダ行
            makeBlock("項目", x: 0.05, y: 0.10, w: 0.20, h: 0.04),
            makeBlock("数量", x: 0.38, y: 0.10, w: 0.15, h: 0.04),
            makeBlock("金額", x: 0.68, y: 0.10, w: 0.20, h: 0.04),
            // データ行 1
            makeBlock("りんご", x: 0.05, y: 0.18, w: 0.20, h: 0.04),
            makeBlock("2", x: 0.38, y: 0.18, w: 0.10, h: 0.04),
            makeBlock("¥300", x: 0.68, y: 0.18, w: 0.18, h: 0.04),
            // データ行 2
            makeBlock("みかん", x: 0.05, y: 0.26, w: 0.20, h: 0.04),
            makeBlock("5", x: 0.38, y: 0.26, w: 0.10, h: 0.04),
            makeBlock("¥500", x: 0.68, y: 0.26, w: 0.18, h: 0.04)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .table)
        #expect(doc.metadata.tableCount == 1)
        #expect(doc.metadata.primaryTableRowCount == 3)
        #expect(doc.metadata.primaryTableColumnCount == 3)
        #expect(doc.metadata.statusSummary == "Table 3×3")

        let expectedMarkdown = """
        | 項目 | 数量 | 金額 |
        | --- | --- | --- |
        | りんご | 2 | ¥300 |
        | みかん | 5 | ¥500 |
        """
        #expect(doc.markdown == expectedMarkdown)
        #expect(doc.html.contains("<table>"))
        #expect(doc.html.contains("<thead>"))
        #expect(doc.html.contains("<th>項目</th>"))
        #expect(doc.html.contains("<tbody>"))
        #expect(doc.html.contains("<td>りんご</td>"))
        #expect(doc.plainText.contains("項目\t数量\t金額"))
        #expect(doc.plainText.contains("りんご\t2\t¥300"))
    }

    /// 見出し（最頻値 1.25 倍以上）・リスト（行頭記号・インデント）・段落が正しく分類されることを検証する
    @Test("非テーブル領域の見出し・リスト・段落検出")
    func detectsHeadingListAndParagraph() {
        let blocks = [
            // 見出し（本文高さ 0.03 の 1.67 倍 = 0.05）
            makeBlock("リリースノート", x: 0.08, y: 0.05, w: 0.45, h: 0.05),
            // 段落（本文高さ 0.03）
            makeBlock("主な変更点は以下の通りです。", x: 0.08, y: 0.14, w: 0.60, h: 0.03),
            // リスト項目 1
            makeBlock("・Vision OCR に対応", x: 0.08, y: 0.22, w: 0.45, h: 0.03),
            // インデント付きサブリスト項目
            makeBlock("- 日本語と英語を認識", x: 0.14, y: 0.27, w: 0.45, h: 0.03),
            // 番号付きリスト
            makeBlock("1. 完全オフライン動作", x: 0.08, y: 0.32, w: 0.45, h: 0.03)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .document)
        #expect(doc.metadata.headingCount == 1)
        #expect(doc.metadata.listItemCount == 3)
        #expect(doc.metadata.statusSummary == "Text Blocks: 5")

        #expect(doc.markdown.contains("## リリースノート"))
        #expect(doc.markdown.contains("主な変更点は以下の通りです。"))
        #expect(doc.markdown.contains("- Vision OCR に対応"))
        #expect(doc.markdown.contains("  - 日本語と英語を認識"))
        #expect(doc.markdown.contains("- 完全オフライン動作"))

        #expect(doc.html.contains("<h2>リリースノート</h2>"))
        #expect(doc.html.contains("<p>主な変更点は以下の通りです。</p>"))
        #expect(doc.html.contains("<ul>"))
        #expect(doc.html.contains("<li>Vision OCR に対応</li>"))
        #expect(doc.html.contains("<li>日本語と英語を認識</li>"))
    }

    /// 段落のみの画像では structureType が .plain になることを検証する
    @Test("段落のみのプレーンテキスト判定")
    func detectsPlainTextOnly() {
        let blocks = [
            makeBlock("1行目の本文テキストです。", x: 0.10, y: 0.10, w: 0.55, h: 0.03),
            makeBlock("2行目の本文テキストです。", x: 0.10, y: 0.14, w: 0.55, h: 0.03),
            makeBlock("次の段落の本文です。", x: 0.10, y: 0.24, w: 0.45, h: 0.03)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .plain)
        #expect(doc.metadata.tableCount == 0)
        #expect(doc.metadata.headingCount == 0)
        #expect(doc.metadata.listItemCount == 0)
        #expect(doc.markdown == "1行目の本文テキストです。\n2行目の本文テキストです。\n\n次の段落の本文です。")
        #expect(doc.html.contains("<p>1行目の本文テキストです。<br>\n2行目の本文テキストです。</p>"))
        #expect(doc.html.contains("<p>次の段落の本文です。</p>"))
    }

    /// 表と通常テキスト（見出し・段落）が混在する画像が Y 座標順に結合され、構造タイプ .table になることを検証する
    @Test("表とテキストの混在レイアウト出力")
    func mixedTableAndTextLayout() {
        let blocks = [
            // 見出し
            makeBlock("月次売上サマリー", x: 0.05, y: 0.05, w: 0.50, h: 0.055),
            // 表（2 列 × 2 行）
            makeBlock("月", x: 0.05, y: 0.16, w: 0.15, h: 0.03),
            makeBlock("売上", x: 0.45, y: 0.16, w: 0.20, h: 0.03),
            makeBlock("10月", x: 0.05, y: 0.22, w: 0.15, h: 0.03),
            makeBlock("120万円", x: 0.45, y: 0.22, w: 0.22, h: 0.03),
            // 表の下の注記段落
            makeBlock("※ 税込金額で記載しています。", x: 0.05, y: 0.34, w: 0.60, h: 0.03),
            makeBlock("詳細は経理部へお問い合わせください。", x: 0.05, y: 0.39, w: 0.65, h: 0.03)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .table)
        #expect(doc.metadata.tableCount == 1)
        #expect(doc.metadata.headingCount == 1)

        // Y 座標順（見出し -> 表 -> 下部テキスト）で出力されていることを確認する
        let headingRange = doc.markdown.range(of: "## 月次売上サマリー")
        let tableRange = doc.markdown.range(of: "| 月 | 売上 |")
        let footerRange = doc.markdown.range(of: "詳細は経理部へお問い合わせください。")

        #expect(headingRange != nil)
        #expect(tableRange != nil)
        #expect(footerRange != nil)
        if let headingRange, let tableRange, let footerRange {
            #expect(headingRange.lowerBound < tableRange.lowerBound)
            #expect(tableRange.lowerBound < footerRange.lowerBound)
        }
    }

    /// HTML 特殊文字および Markdown テーブルセル内のパイプ・改行が正しくエスケープされることを検証する
    @Test("HTML 特殊文字と Markdown セルのエスケープ")
    func escapesHTMLAndMarkdownSpecialCharacters() {
        let blocks = [
            makeBlock("Key <A&B>", x: 0.05, y: 0.10, w: 0.25, h: 0.04),
            makeBlock("Value | Desc", x: 0.45, y: 0.10, w: 0.30, h: 0.04),
            makeBlock("\"quote\"", x: 0.05, y: 0.18, w: 0.20, h: 0.04),
            makeBlock("a | b\nc", x: 0.45, y: 0.18, w: 0.25, h: 0.04)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .table)
        #expect(doc.markdown.contains("Value \\| Desc"))
        #expect(doc.markdown.contains("a \\| b<br>c"))
        #expect(doc.html.contains("<th>Key &lt;A&amp;B&gt;</th>"))
        #expect(doc.html.contains("<td>&quot;quote&quot;</td>"))
    }

    /// 画面幅で折り返された 2 行見出し（2 行目のボックス高さがディセンダ差でわずかに小さい場合を含む）が 1 つの見出しとして結合されることを検証する
    @Test("折り返された複数行見出しの結合")
    func mergesWrappedMultiLineHeading() {
        let blocks = [
            // 折り返された見出し（1 行目はディセンダありで高さ 0.045、2 行目は高さ 0.0376 ≒ 0.835 倍・行間密接）
            makeBlock("docs（typing）：日本語変換タイピングに従来ソフトとの違いと実践的価値を伝える", x: 0.02, y: 0.05, w: 0.96, h: 0.045),
            makeBlock("アピール文を追加", x: 0.02, y: 0.095, w: 0.25, h: 0.0376),
            // 見出しの下の通常本文（最頻値 0.03）
            makeBlock("本文1行目の説明テキストです。", x: 0.02, y: 0.19, w: 0.80, h: 0.03),
            makeBlock("本文2行目の説明テキストです。", x: 0.02, y: 0.23, w: 0.75, h: 0.03),
            makeBlock("本文3行目の説明テキストです。", x: 0.02, y: 0.27, w: 0.70, h: 0.03)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .document)
        #expect(doc.metadata.headingCount == 1)
        #expect(doc.markdown.contains("## docs（typing）：日本語変換タイピングに従来ソフトとの違いと実践的価値を伝えるアピール文を追加"))
        #expect(doc.html.contains("<h2>docs（typing）：日本語変換タイピングに従来ソフトとの違いと実践的価値を伝えるアピール文を追加</h2>"))
        // 本文は見出しに吸い込まれず段落として独立していること
        #expect(doc.html.contains("<p>本文1行目の説明テキストです。"))
    }

    /// 両方の行が見出しサイズを満たす英語の折り返し見出しがスペース区切りで 1 つの見出しに結合されることを検証する
    @Test("英語の折り返し見出しの結合")
    func mergesWrappedEnglishHeadingWithSpace() {
        let blocks = [
            makeBlock("Building Offline Native macOS", x: 0.05, y: 0.05, w: 0.88, h: 0.05),
            makeBlock("Utilities with Vision", x: 0.05, y: 0.11, w: 0.55, h: 0.049),
            makeBlock("Body line 1.", x: 0.05, y: 0.22, w: 0.60, h: 0.03),
            makeBlock("Body line 2.", x: 0.05, y: 0.26, w: 0.60, h: 0.03),
            makeBlock("Body line 3.", x: 0.05, y: 0.30, w: 0.60, h: 0.03)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.metadata.headingCount == 1)
        #expect(doc.markdown.contains("## Building Offline Native macOS Utilities with Vision"))
        #expect(doc.html.contains("<h2>Building Offline Native macOS Utilities with Vision</h2>"))
    }

    /// 見出し 2 行のみの切り抜き画像でディセンダ差により 1 行目高さが 2 行目の 1.3 倍になった場合も 1 つの見出しへ結合されることを検証する
    @Test("2 行切り抜き見出しのディセンダ差を含む折り返し結合")
    func mergesCroppedTwoLineHeadingDespiteDescenderHeightDiff() {
        let blocks = [
            makeBlock("docs（typing）：日本語変換タイピングに従来ソフトとの違いと実践的価値を伝える", x: 0.0, y: 0.05, w: 0.996, h: 0.55),
            makeBlock("アピール文を追加 ・", x: 0.0, y: 0.55, w: 0.25, h: 0.42)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.metadata.headingCount == 1)
        #expect(doc.markdown == "## docs（typing）：日本語変換タイピングに従来ソフトとの違いと実践的価値を伝えるアピール文を追加 ・")
    }

    /// 段落内で右端まで達した折り返し行は 1 行に結合され、文末句点や短い行の意図的な改行は維持されることを検証する
    @Test("段落の自動折り返し結合と意図的改行の維持")
    func distinguishesSoftWrapFromIntentionalLineBreakInParagraph() {
        let blocks = [
            // 右端 0.96 まで到達し終端記号なし → 自動折り返しとして次行と結合される
            makeBlock("画面幅の都合で右端まで到達して自動的に折り返", x: 0.04, y: 0.10, w: 0.92, h: 0.03),
            makeBlock("された文章です。", x: 0.04, y: 0.14, w: 0.28, h: 0.03),
            // 直前の行が句点「。」で終わり、しかも幅が短い → 意図的な改行として別行を維持する
            makeBlock("こちらは意図的に改行された次の行です。", x: 0.04, y: 0.18, w: 0.62, h: 0.03)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .plain)
        #expect(doc.markdown == "画面幅の都合で右端まで到達して自動的に折り返された文章です。\nこちらは意図的に改行された次の行です。")
    }
}
