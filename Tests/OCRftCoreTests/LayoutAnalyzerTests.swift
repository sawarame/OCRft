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
    /// - Parameter boldRanges: 太字とする文字インデックス範囲配列（既定値は空配列）
    /// - Returns: 生成された RecognizedBlock
    private func makeBlock(
        _ text: String,
        x: CGFloat,
        y: CGFloat,
        w: CGFloat,
        h: CGFloat,
        boldRanges: [Range<Int>] = []
    ) -> RecognizedBlock {
        RecognizedBlock(
            text: text,
            boundingBox: CGRect(x: x, y: y, width: w, height: h),
            estimatedFontHeight: h,
            boldRanges: boldRanges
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
        #expect(doc.html.contains("<td>a | b<br>c</td>"))
        #expect(doc.plainText.contains("a | b c"))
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

    /// 縦中央揃え・複数行セル（2〜5 行折り返しと意図的改行の混在）を含む表が 1 つの表として復元されることを検証する
    @Test("縦中央揃えと複数行セル（自動折り返し結合・意図的改行維持）の表復元")
    func detectsVerticallyCenteredMultiLineCellTable() {
        let blocks = [
            // ヘッダ行
            makeBlock("チェック項目", x: 0.03, y: 0.07, w: 0.11, h: 0.05),
            makeBlock("基準", x: 0.24, y: 0.07, w: 0.20, h: 0.05),
            makeBlock("現状", x: 0.59, y: 0.07, w: 0.13, h: 0.05),
            makeBlock("判定", x: 0.93, y: 0.07, w: 0.04, h: 0.05),
            // データ行 1（2 列目が 2 行折り返し、他列は縦中央揃え）
            makeBlock("電子署名と検証", x: 0.03, y: 0.205, w: 0.15, h: 0.05),
            makeBlock("Developer ID 署名と事前検証が必須", x: 0.24, y: 0.175, w: 0.32, h: 0.05),
            makeBlock("（セキュリティ確認を通過）", x: 0.24, y: 0.235, w: 0.17, h: 0.045),
            makeBlock("署名済みパッケージを配布済み", x: 0.59, y: 0.205, w: 0.28, h: 0.05),
            makeBlock("OK", x: 0.93, y: 0.21, w: 0.035, h: 0.04),
            // データ行 2（2 列目と 3 列目が 2 行折り返し、他列は縦中央揃え）
            makeBlock("配布・更新管理", x: 0.03, y: 0.385, w: 0.18, h: 0.05),
            makeBlock("安定した公開URL・継続メンテナン", x: 0.24, y: 0.355, w: 0.32, h: 0.048),
            makeBlock("ス", x: 0.24, y: 0.415, w: 0.02, h: 0.048),
            makeBlock("SemVer の Releases と", x: 0.59, y: 0.355, w: 0.25, h: 0.048),
            makeBlock("example.com", x: 0.59, y: 0.415, w: 0.17, h: 0.042),
            makeBlock("OK", x: 0.93, y: 0.385, w: 0.035, h: 0.045),
            // データ行 3（2 列目が 5 行：自動折り返し + 意図的改行、3 列目も意図的改行、表末尾に 1 セグメント行が連続）
            makeBlock("利用実績", x: 0.03, y: 0.65, w: 0.15, h: 0.05),
            makeBlock("一般基準：75+ stars (or 30 forks / 30", x: 0.24, y: 0.53, w: 0.32, h: 0.05),
            makeBlock("watchers)", x: 0.24, y: 0.59, w: 0.09, h: 0.045),
            makeBlock("推奨基準（Self-Submission）：", x: 0.24, y: 0.65, w: 0.315, h: 0.048),
            makeBlock("225+ stars (or 90 forks / 90", x: 0.24, y: 0.71, w: 0.25, h: 0.045),
            makeBlock("watchers)", x: 0.24, y: 0.765, w: 0.09, h: 0.04),
            makeBlock("0 stars / 0 forks / 0 watchers", x: 0.59, y: 0.625, w: 0.24, h: 0.04),
            makeBlock("（作成日：2026-11-13）", x: 0.59, y: 0.68, w: 0.19, h: 0.045),
            makeBlock("未達", x: 0.93, y: 0.65, w: 0.04, h: 0.05)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .table)
        #expect(doc.metadata.tableCount == 1)
        #expect(doc.metadata.primaryTableRowCount == 4)
        #expect(doc.metadata.primaryTableColumnCount == 4)

        let expectedMarkdown = """
        | チェック項目 | 基準 | 現状 | 判定 |
        | --- | --- | --- | --- |
        | 電子署名と検証 | Developer ID 署名と事前検証が必須（セキュリティ確認を通過） | 署名済みパッケージを配布済み | OK |
        | 配布・更新管理 | 安定した公開URL・継続メンテナンス | SemVer の Releases と example.com | OK |
        | 利用実績 | 一般基準：75+ stars (or 30 forks / 30 watchers)<br>推奨基準（Self-Submission）： 225+ stars (or 90 forks / 90 watchers) | 0 stars / 0 forks / 0 watchers<br>（作成日：2026-11-13） | 未達 |
        """
        #expect(doc.markdown == expectedMarkdown)
        #expect(doc.html.contains("<td>一般基準：75+ stars (or 30 forks / 30 watchers)<br>推奨基準（Self-Submission）： 225+ stars (or 90 forks / 90 watchers)</td>"))
        #expect(doc.html.contains("<td>0 stars / 0 forks / 0 watchers<br>（作成日：2026-11-13）</td>"))
        // Plain Text（TSV）では 4 行構成を維持し、セル内改行が半角スペースへ正規化されること
        let tsvLines = doc.plainText.components(separatedBy: "\n")
        #expect(tsvLines.count == 4)
        #expect(tsvLines[3].contains("0 stars / 0 forks / 0 watchers （作成日：2026-11-13）"))
    }

    /// 上揃え（vertical-align: top）の複数行セルを含む表が 1 つの表として復元されることを検証する
    @Test("上揃え複数行セル表の復元と折り返し・意図的改行の判別")
    func detectsTopAlignedMultiLineCellTable() {
        let blocks = [
            // ヘッダ行
            makeBlock("機能", x: 0.04, y: 0.06, w: 0.16, h: 0.04),
            makeBlock("詳細説明", x: 0.28, y: 0.06, w: 0.36, h: 0.04),
            makeBlock("状態", x: 0.78, y: 0.06, w: 0.12, h: 0.04),
            // 行 1（2 列目が 3 行：自動折り返し + 意図的改行、他列は上揃え）
            makeBlock("自動解析", x: 0.04, y: 0.16, w: 0.16, h: 0.04),
            makeBlock("画像内のレイアウト構造を解析して自動整", x: 0.28, y: 0.16, w: 0.42, h: 0.04),
            makeBlock("形します。", x: 0.28, y: 0.21, w: 0.12, h: 0.04),
            makeBlock("オフラインで動作", x: 0.28, y: 0.26, w: 0.18, h: 0.04),
            makeBlock("完了", x: 0.78, y: 0.16, w: 0.10, h: 0.04),
            // 行 2（2 列目が 2 行折り返し、他列は上揃え）
            makeBlock("出力形式", x: 0.04, y: 0.36, w: 0.16, h: 0.04),
            makeBlock("Markdown と HTML とプレーンテキストに", x: 0.28, y: 0.36, w: 0.42, h: 0.04),
            makeBlock("対応", x: 0.28, y: 0.41, w: 0.06, h: 0.04),
            makeBlock("完了", x: 0.78, y: 0.36, w: 0.10, h: 0.04)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .table)
        #expect(doc.metadata.tableCount == 1)
        #expect(doc.metadata.primaryTableRowCount == 3)
        #expect(doc.metadata.primaryTableColumnCount == 3)

        let expectedMarkdown = """
        | 機能 | 詳細説明 | 状態 |
        | --- | --- | --- |
        | 自動解析 | 画像内のレイアウト構造を解析して自動整形します。<br>オフラインで動作 | 完了 |
        | 出力形式 | Markdown と HTML とプレーンテキストに対応 | 完了 |
        """
        #expect(doc.markdown == expectedMarkdown)
    }

    /// 下揃え（vertical-align: bottom）の複数行セルを含む表で、先行する折り返し行がヘッダへ誤吸収されず下側データ行へ統合されることを検証する
    @Test("下揃え複数行セル表の復元とヘッダ誤吸収防止")
    func detectsBottomAlignedMultiLineCellTable() {
        let blocks = [
            // ヘッダ行
            makeBlock("項目", x: 0.04, y: 0.06, w: 0.16, h: 0.04),
            makeBlock("説明", x: 0.28, y: 0.06, w: 0.36, h: 0.04),
            makeBlock("結果", x: 0.78, y: 0.06, w: 0.12, h: 0.04),
            // 行 1（2 列目が 3 行、他列は最下行に下揃え）
            makeBlock("画面幅に合わせて複数行へ折り返された", x: 0.28, y: 0.16, w: 0.42, h: 0.04),
            makeBlock("長い説明文の2行目が続き", x: 0.28, y: 0.21, w: 0.41, h: 0.04),
            makeBlock("検査A", x: 0.04, y: 0.26, w: 0.14, h: 0.04),
            makeBlock("最終行で完結します。", x: 0.28, y: 0.26, w: 0.22, h: 0.04),
            makeBlock("OK", x: 0.78, y: 0.26, w: 0.08, h: 0.04),
            // 行 2（単一行）
            makeBlock("検査B", x: 0.04, y: 0.36, w: 0.14, h: 0.04),
            makeBlock("単一行の項目", x: 0.28, y: 0.36, w: 0.20, h: 0.04),
            makeBlock("OK", x: 0.78, y: 0.36, w: 0.08, h: 0.04)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .table)
        #expect(doc.metadata.tableCount == 1)
        #expect(doc.metadata.primaryTableRowCount == 3)
        #expect(doc.metadata.primaryTableColumnCount == 3)

        let expectedMarkdown = """
        | 項目 | 説明 | 結果 |
        | --- | --- | --- |
        | 検査A | 画面幅に合わせて複数行へ折り返された長い説明文の2行目が続き最終行で完結します。 | OK |
        | 検査B | 単一行の項目 | OK |
        """
        #expect(doc.markdown == expectedMarkdown)
    }

    /// 複数行セル表の前後に見出し・段落・リストが混在していても、非テーブル要素が表へ誤巻き込みされないことを検証する
    @Test("複数行セル表と前後テキスト（見出し・段落・リスト）の混在レイアウト")
    func preservesSurroundingSectionsAroundMultiLineTable() {
        let blocks = [
            // 表の前の見出しと導入段落
            makeBlock("チェック一覧", x: 0.04, y: 0.03, w: 0.40, h: 0.055),
            makeBlock("最新の確認結果は以下の通りです。", x: 0.04, y: 0.11, w: 0.55, h: 0.03),
            // 複数行セルを含む表（2 行 × 3 列）
            makeBlock("項目", x: 0.04, y: 0.19, w: 0.14, h: 0.03),
            makeBlock("内容", x: 0.26, y: 0.19, w: 0.36, h: 0.03),
            makeBlock("状態", x: 0.76, y: 0.19, w: 0.12, h: 0.03),
            makeBlock("署名", x: 0.04, y: 0.275, w: 0.14, h: 0.03),
            makeBlock("公式証明書による署名と公証が完", x: 0.26, y: 0.255, w: 0.40, h: 0.03),
            makeBlock("了済み", x: 0.26, y: 0.295, w: 0.10, h: 0.03),
            makeBlock("OK", x: 0.76, y: 0.275, w: 0.08, h: 0.03),
            // 表の直後の箇条書きリストと注記段落
            makeBlock("- 補足事項は運用手順書を参照してください", x: 0.04, y: 0.36, w: 0.52, h: 0.03),
            makeBlock("※ 毎月更新されます。", x: 0.04, y: 0.44, w: 0.36, h: 0.03)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .table)
        #expect(doc.metadata.tableCount == 1)
        #expect(doc.metadata.primaryTableRowCount == 2)
        #expect(doc.metadata.primaryTableColumnCount == 3)
        #expect(doc.metadata.headingCount == 1)
        #expect(doc.metadata.listItemCount == 1)
        #expect(doc.markdown.contains("## チェック一覧"))
        #expect(doc.markdown.contains("最新の確認結果は以下の通りです。"))
        #expect(doc.markdown.contains("| 署名 | 公式証明書による署名と公証が完了済み | OK |"))
        #expect(doc.markdown.contains("- 補足事項は運用手順書を参照してください"))
        #expect(doc.markdown.contains("※ 毎月更新されます。"))
    }

    /// ヘッダ文字が短い 2 列テーブルで、偶数行セル（2 行 / 4 行）＋縦中央揃えにより論理行の全クラスタが 1 セグメントになる場合も 1 つの表として復元されることを検証する
    @Test("ヘッダが短い 2 列テーブルと偶数行セル縦中央揃え（Y 重なり複数列）の復元")
    func detectsTwoColumnTableWithShortHeaderAndEvenLineVerticallyCenteredCells() {
        let blocks = [
            // ヘッダ行（右列のテキストが短く maxX = 0.42 だが、データ行は 0.82 まで伸びる）
            makeBlock("項目", x: 0.03, y: 0.05, w: 0.04, h: 0.03),
            makeBlock("対応", x: 0.38, y: 0.05, w: 0.04, h: 0.03),
            // 行 1（3 行セル＋縦中央揃え：1 行目がヘッダより右へ大きく伸びる 1 セグメント行）
            makeBlock("for macOS を除去し、公式サイトのタイトルに合", x: 0.38, y: 0.12, w: 0.43, h: 0.035),
            makeBlock("desc", x: 0.03, y: 0.16, w: 0.05, h: 0.025),
            makeBlock("わせて説明文を最新仕様へ", x: 0.38, y: 0.158, w: 0.39, h: 0.028),
            makeBlock("更新", x: 0.38, y: 0.19, w: 0.12, h: 0.03),
            // 行 2（4 行セル＋縦中央揃え：左列が 2 行目と 3 行目の間にあり全行 1 セグメント）
            makeBlock("グループAの設定項目一覧を整理し", x: 0.38, y: 0.26, w: 0.43, h: 0.03),
            makeBlock("関連するセクション間へ空行を挿入", x: 0.38, y: 0.298, w: 0.43, h: 0.03),
            makeBlock("空行ルール", x: 0.03, y: 0.314, w: 0.15, h: 0.034),
            makeBlock("したうえで不要な重複定義を削除し", x: 0.38, y: 0.332, w: 0.43, h: 0.03),
            makeBlock("て可読性を改善", x: 0.38, y: 0.369, w: 0.20, h: 0.032),
            // 行 3（単一行）
            makeBlock("末尾改行", x: 0.03, y: 0.44, w: 0.08, h: 0.032),
            makeBlock("ファイル末尾に改行を 1 つ追加", x: 0.38, y: 0.44, w: 0.27, h: 0.032),
            // 行 4（表末尾に 2 行セル＋縦中央揃えが 2 行連続：全行 1 セグメントだが Y 重なりで 2 列形成）
            makeBlock("homepage を公式サイトの正規 URL へ変", x: 0.38, y: 0.51, w: 0.435, h: 0.034),
            makeBlock("homepage 設定", x: 0.03, y: 0.532, w: 0.20, h: 0.028),
            makeBlock("更（補足事項は下部を参照）", x: 0.38, y: 0.547, w: 0.38, h: 0.03),
            makeBlock("現行仕様に従い対応バージョン指定を", x: 0.38, y: 0.615, w: 0.43, h: 0.035),
            makeBlock("動作環境", x: 0.03, y: 0.638, w: 0.16, h: 0.032),
            makeBlock("維持（補足事項は下部を参照）", x: 0.38, y: 0.653, w: 0.32, h: 0.032)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .table)
        #expect(doc.metadata.tableCount == 1)
        #expect(doc.metadata.primaryTableRowCount == 6)
        #expect(doc.metadata.primaryTableColumnCount == 2)

        let expectedMarkdown = """
        | 項目 | 対応 |
        | --- | --- |
        | desc | for macOS を除去し、公式サイトのタイトルに合わせて説明文を最新仕様へ更新 |
        | 空行ルール | グループAの設定項目一覧を整理し関連するセクション間へ空行を挿入したうえで不要な重複定義を削除して可読性を改善 |
        | 末尾改行 | ファイル末尾に改行を 1 つ追加 |
        | homepage 設定 | homepage を公式サイトの正規 URL へ変更（補足事項は下部を参照） |
        | 動作環境 | 現行仕様に従い対応バージョン指定を維持（補足事項は下部を参照） |
        """
        #expect(doc.markdown == expectedMarkdown)
    }

    /// ぶら下げインデント付きで右端折り返しされた箇条書きリストが、分断されず 1 つのリストとして結合されることを検証する
    @Test("ぶら下げインデント付き折り返し箇条書きリストの結合")
    func mergesWrappedBulletListWithHangingIndent() {
        let blocks = [
            // 1 項目目（右端折り返し + ぶら下げインデント）
            makeBlock("• 視覚効果の設定: 共通消失点による 3D 傾き角度を控えめに抑え、スライド等のアニ", x: 0.01, y: 0.03, w: 0.98, h: 0.08),
            makeBlock("メーション抑止を維持する。", x: 0.04, y: 0.12, w: 0.25, h: 0.078),
            // 2 項目目（右端折り返し + ぶら下げインデント）
            makeBlock("・ 画面サイズの調整: 異なる縦横比のサムネイルが混在しても基準ラインが揃い、破綻", x: 0.01, y: 0.23, w: 0.97, h: 0.08),
            makeBlock("なく傾くこと。", x: 0.04, y: 0.32, w: 0.14, h: 0.072),
            // 3 項目目（単一行）
            makeBlock("• 単一行の項目: 短い説明文はそのまま 1 行で出力する。", x: 0.01, y: 0.43, w: 0.72, h: 0.08),
            // 4 項目目（英語境界を含む右端折り返し）
            makeBlock("• 動作仕様: ウィンドウ終了やファイルドラッグ中の Tab", x: 0.01, y: 0.54, w: 0.92, h: 0.08),
            makeBlock("Launch 動作に影響を与えないこと。", x: 0.04, y: 0.64, w: 0.42, h: 0.076)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .document)
        #expect(doc.metadata.listItemCount == 4)

        let expectedMarkdown = """
        - 視覚効果の設定: 共通消失点による 3D 傾き角度を控えめに抑え、スライド等のアニメーション抑止を維持する。
        - 画面サイズの調整: 異なる縦横比のサムネイルが混在しても基準ラインが揃い、破綻なく傾くこと。
        - 単一行の項目: 短い説明文はそのまま 1 行で出力する。
        - 動作仕様: ウィンドウ終了やファイルドラッグ中の Tab Launch 動作に影響を与えないこと。
        """
        #expect(doc.markdown == expectedMarkdown)
        #expect(doc.plainText == expectedMarkdown)

        let expectedHTML = """
        <ul>
          <li>視覚効果の設定: 共通消失点による 3D 傾き角度を控えめに抑え、スライド等のアニメーション抑止を維持する。</li>
          <li>画面サイズの調整: 異なる縦横比のサムネイルが混在しても基準ラインが揃い、破綻なく傾くこと。</li>
          <li>単一行の項目: 短い説明文はそのまま 1 行で出力する。</li>
          <li>動作仕様: ウィンドウ終了やファイルドラッグ中の Tab Launch 動作に影響を与えないこと。</li>
        </ul>
        """
        #expect(doc.html == expectedHTML)
    }

    /// ぶら下げインデントなし（左端揃え）で右端折り返しされたリスト項目が 1 項目として結合されることを検証する
    @Test("左端揃え（インデントなし）折り返しリストの結合")
    func mergesWrappedBulletListWithoutHangingIndent() {
        let blocks = [
            makeBlock("- 画面右端まで到達して左端揃えのまま折り返", x: 0.04, y: 0.10, w: 0.92, h: 0.04),
            makeBlock("された箇条書きの続きテキストです。", x: 0.04, y: 0.155, w: 0.50, h: 0.04),
            makeBlock("- 2 番目のリスト項目です。", x: 0.04, y: 0.23, w: 0.42, h: 0.04)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .document)
        #expect(doc.metadata.listItemCount == 2)
        #expect(doc.markdown == "- 画面右端まで到達して左端揃えのまま折り返された箇条書きの続きテキストです。\n- 2 番目のリスト項目です。")
        #expect(doc.html.contains("<li>画面右端まで到達して左端揃えのまま折り返された箇条書きの続きテキストです。</li>"))
        #expect(!doc.html.contains("<p>"))
    }

    /// 番号付きリスト・ネストされたサブリスト・3 行以上にわたる折り返しリスト項目が正しく結合されることを検証する
    @Test("番号付き・サブリスト・3 行以上の折り返しリスト結合")
    func mergesWrappedNumberedSublistAndThreeLineListItem() {
        let blocks = [
            // 番号付きリストの 3 行折り返し（2 行目・3 行目ともにぶら下げインデント位置に揃う）
            makeBlock("1. 複数行にわたって画面右端で折り返される長い説明文の1行目となり右端ま", x: 0.04, y: 0.05, w: 0.92, h: 0.03),
            makeBlock("で到達して2行目へ続きさらに右端付近まで文字が並んで折り返", x: 0.08, y: 0.095, w: 0.88, h: 0.03),
            makeBlock("された3行目の末尾テキストです。", x: 0.08, y: 0.14, w: 0.42, h: 0.03),
            // インデント付きサブリストの 2 行折り返し
            makeBlock("- サブリスト項目も右端まで到達して自動的に折り返", x: 0.10, y: 0.20, w: 0.86, h: 0.03),
            makeBlock("された場合は親インデント階層を維持したまま結合される。", x: 0.13, y: 0.245, w: 0.68, h: 0.03),
            // 次の番号付きリスト（単一行）
            makeBlock("2. 最後の項目です。", x: 0.04, y: 0.30, w: 0.30, h: 0.03)
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.structureType == .document)
        #expect(doc.metadata.listItemCount == 3)

        let expectedMarkdown = """
        - 複数行にわたって画面右端で折り返される長い説明文の1行目となり右端まで到達して2行目へ続きさらに右端付近まで文字が並んで折り返された3行目の末尾テキストです。
          - サブリスト項目も右端まで到達して自動的に折り返された場合は親インデント階層を維持したまま結合される。
        - 最後の項目です。
        """
        #expect(doc.markdown == expectedMarkdown)
    }

    /// 文末終端記号後・右端未達・親レベルへ戻る通常段落・見出しがリスト項目へ誤吸収されないことを検証する
    @Test("リスト直後の通常段落・見出しの誤結合防止")
    func preventsFalseListContinuationForTrailingParagraphsAndHeadings() {
        // ケース 1: 文末句点「。」で終わり右端まで達したリスト項目直後の通常段落
        let afterSentenceEndBlocks = [
            makeBlock("- 画面右端まで記述されたうえで文末句点で完結しているリスト項目です。", x: 0.04, y: 0.08, w: 0.92, h: 0.03),
            makeBlock("こちらはリストの直後に配置された通常の補足段落です。", x: 0.04, y: 0.125, w: 0.60, h: 0.03)
        ]
        let doc1 = analyzer.analyze(afterSentenceEndBlocks)
        #expect(doc1.metadata.listItemCount == 1)
        #expect(doc1.markdown == "- 画面右端まで記述されたうえで文末句点で完結しているリスト項目です。\n\nこちらはリストの直後に配置された通常の補足段落です。")

        // ケース 2: 右端未達のリスト項目直後の通常段落
        let afterShortItemBlocks = [
            makeBlock("- 短いリスト項目", x: 0.04, y: 0.08, w: 0.32, h: 0.03),
            makeBlock("次の行に続く独立した通常段落のテキストです。", x: 0.04, y: 0.125, w: 0.90, h: 0.03)
        ]
        let doc2 = analyzer.analyze(afterShortItemBlocks)
        #expect(doc2.metadata.listItemCount == 1)
        #expect(doc2.markdown == "- 短いリスト項目\n\n次の行に続く独立した通常段落のテキストです。")

        // ケース 3: ネストされたサブリスト直後に親レベル（左端）へ戻る通常段落
        let afterSublistParentParagraphBlocks = [
            makeBlock("- 親リスト項目", x: 0.04, y: 0.05, w: 0.30, h: 0.03),
            makeBlock("- インデントされたサブリスト項目が右端付近まで到達している行", x: 0.10, y: 0.10, w: 0.86, h: 0.03),
            makeBlock("親レベルの左端に戻る通常段落はサブリストに吸い込まれない。", x: 0.04, y: 0.145, w: 0.72, h: 0.03)
        ]
        let doc3 = analyzer.analyze(afterSublistParentParagraphBlocks)
        #expect(doc3.metadata.listItemCount == 2)
        #expect(doc3.markdown == "- 親リスト項目\n  - インデントされたサブリスト項目が右端付近まで到達している行\n\n親レベルの左端に戻る通常段落はサブリストに吸い込まれない。")

        // ケース 4: リスト項目直後の見出しサイズ行
        let afterListHeadingBlocks = [
            makeBlock("- 本文1項目目の説明テキストが右端付近まで伸びている行", x: 0.04, y: 0.08, w: 0.90, h: 0.03),
            makeBlock("次のセクション見出し", x: 0.04, y: 0.125, w: 0.45, h: 0.05),
            makeBlock("見出し下の本文テキスト1。", x: 0.04, y: 0.20, w: 0.50, h: 0.03),
            makeBlock("見出し下の本文テキスト2。", x: 0.04, y: 0.24, w: 0.50, h: 0.03)
        ]
        let doc4 = analyzer.analyze(afterListHeadingBlocks)
        #expect(doc4.metadata.listItemCount == 1)
        #expect(doc4.metadata.headingCount == 1)
        #expect(doc4.markdown.contains("- 本文1項目目の説明テキストが右端付近まで伸びている行\n\n## 次のセクション見出し"))
    }

    /// 段落のインライン太字・ブロック全体太字・隣接太字結合・前後空白トリミングおよび Plain Text 非装飾を検証する
    @Test("段落のインライン太字・ブロック全体太字・隣接結合・空白トリミングと Plain Text 非装飾")
    func rendersInlineAndBlockBoldInParagraphsWithoutAffectingPlainText() {
        let blocks = [
            // インライン部分太字（前後空白を含む範囲は装飾外へトリミングされる）
            makeBlock("通常 重要ポイント 本文", x: 0.05, y: 0.10, w: 0.50, h: 0.03, boldRanges: [2..<10]),
            // 同一行で隣接結合される 2 つの太字ブロック（1 つの太字スパンへ統合される）
            makeBlock("Hello", x: 0.05, y: 0.20, w: 0.12, h: 0.03, boldRanges: [0..<5]),
            makeBlock("World", x: 0.18, y: 0.20, w: 0.12, h: 0.03, boldRanges: [0..<5])
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.markdown == "通常 **重要ポイント** 本文\n\n**Hello World**")
        #expect(doc.html == "<p>通常 <strong>重要ポイント</strong> 本文</p>\n<p><strong>Hello World</strong></p>")
        #expect(doc.plainText == "通常 重要ポイント 本文\n\nHello World")
        #expect(!doc.plainText.contains("**"))
        #expect(!doc.plainText.contains("<strong>"))
    }

    /// リスト行頭記号除去およびソフトラップ継続行結合時に太字スパンのオフセットが正確に追従することを検証する
    @Test("リスト記号除去とソフトラップ結合時の太字スパン追従")
    func preservesBoldSpansAcrossListMarkerStrippingAndSoftWrapMerging() {
        let blocks = [
            // 箇条書き（・除去後、0..<8 の「視覚効果の設定：」が太字のまま維持される）
            makeBlock("・視覚効果の設定：画面のアニメーションを抑える設定が有効な場合は動きを控え", x: 0.04, y: 0.08, w: 0.90, h: 0.03, boldRanges: [1..<9]),
            // 折り返し継続行の途中「負荷を軽減」が太字
            makeBlock("めにし、操作時の負荷を軽減する。", x: 0.07, y: 0.12, w: 0.50, h: 0.03, boldRanges: [8..<13]),
            // 番号付きリスト（"1. " 除去後、先頭ラベルのみ太字）
            makeBlock("1. 重要項目：短い説明です。", x: 0.04, y: 0.18, w: 0.45, h: 0.03, boldRanges: [3..<8])
        ]

        let doc = analyzer.analyze(blocks)

        let expectedMarkdown = """
        - **視覚効果の設定：**画面のアニメーションを抑える設定が有効な場合は動きを控えめにし、操作時の**負荷を軽減**する。
        - **重要項目：**短い説明です。
        """
        #expect(doc.markdown == expectedMarkdown)

        let expectedHTML = """
        <ul>
          <li><strong>視覚効果の設定：</strong>画面のアニメーションを抑える設定が有効な場合は動きを控えめにし、操作時の<strong>負荷を軽減</strong>する。</li>
          <li><strong>重要項目：</strong>短い説明です。</li>
        </ul>
        """
        #expect(doc.html == expectedHTML)
        #expect(!doc.plainText.contains("**"))

        // PreviewHTMLBuilder でも生成 Markdown の太字が正しく <strong> へ変換されることを確認する
        let previewHTML = PreviewHTMLBuilder().convertMarkdownToHTML(doc.markdown)
        #expect(previewHTML.contains("<strong>視覚効果の設定：</strong>"))
        #expect(previewHTML.contains("<strong>負荷を軽減</strong>"))
    }

    /// 見出しおよび表ヘッダー行は太字範囲が付与されていても二重装飾されず、データセルのみ太字出力されることを検証する
    @Test("見出しおよび表ヘッダーの太字二重装飾除外")
    func excludesBoldMarkupFromHeadingsAndTableHeaders() {
        let blocks = [
            // 見出し（全体太字が付与されていても ## **...** / <h2><strong>...</strong></h2> にしない）
            makeBlock("月次レポート", x: 0.05, y: 0.04, w: 0.35, h: 0.06, boldRanges: [0..<6]),
            // 本文段落（太字あり）
            makeBlock("要点：売上は好調です。", x: 0.05, y: 0.13, w: 0.45, h: 0.03, boldRanges: [0..<3]),
            // 表ヘッダー（全体太字が付与されていても二重装飾しない）
            makeBlock("項目", x: 0.05, y: 0.22, w: 0.20, h: 0.03, boldRanges: [0..<2]),
            makeBlock("結果", x: 0.40, y: 0.22, w: 0.20, h: 0.03, boldRanges: [0..<2]),
            // 表データ行（データセルは太字反映）
            makeBlock("達成率", x: 0.05, y: 0.28, w: 0.20, h: 0.03, boldRanges: [0..<3]),
            makeBlock("未達", x: 0.40, y: 0.28, w: 0.20, h: 0.03, boldRanges: [0..<2])
        ]

        let doc = analyzer.analyze(blocks)

        #expect(doc.markdown.contains("## 月次レポート"))
        #expect(!doc.markdown.contains("## **"))
        #expect(doc.markdown.contains("**要点：**売上は好調です。"))
        #expect(doc.markdown.contains("| 項目 | 結果 |"))
        #expect(!doc.markdown.contains("| **項目** |"))
        #expect(doc.markdown.contains("| **達成率** | **未達** |"))

        #expect(doc.html.contains("<h2>月次レポート</h2>"))
        #expect(doc.html.contains("<th>項目</th>"))
        #expect(doc.html.contains("<th>結果</th>"))
        #expect(!doc.html.contains("<th><strong>"))
        #expect(doc.html.contains("<td><strong>達成率</strong></td>"))
        #expect(doc.html.contains("<td><strong>未達</strong></td>"))
        #expect(!doc.plainText.contains("**"))
    }

    /// 表データセル内の意図的改行跨ぎ太字・パイプ文字・HTML 特殊文字エスケープの整合性を検証する
    @Test("表セル内改行跨ぎ太字とパイプ・HTML エスケープ共存")
    func handlesBoldAcrossTableCellLineBreaksAndEscaping() {
        let blocks = [
            // ヘッダー行
            makeBlock("キー", x: 0.05, y: 0.08, w: 0.20, h: 0.03),
            makeBlock("詳細", x: 0.35, y: 0.08, w: 0.55, h: 0.03),
            // データ行（1 列目に縦中央揃え相当の 1 行、2 列目に意図的改行を含む 2 行の太字＋特殊文字）
            makeBlock("A&B", x: 0.05, y: 0.195, w: 0.20, h: 0.03, boldRanges: [0..<3]),
            makeBlock("条件: x < y | z。", x: 0.35, y: 0.17, w: 0.35, h: 0.03, boldRanges: [4..<15]),
            makeBlock("注意: \"重要\"", x: 0.35, y: 0.215, w: 0.30, h: 0.03, boldRanges: [0..<8])
        ]

        let doc = analyzer.analyze(blocks)

        // Markdown: パイプは \| にエスケープされ、<br> を跨ぐ太字は行ごとに開閉されること
        #expect(doc.markdown.contains("| **A&B** | 条件: **x < y \\| z。**<br>**注意: \"重要\"** |"))

        // HTML: 特殊文字はエスケープされ、<strong> タグが <br> を跨がず正しく開閉されること
        #expect(doc.html.contains("<td><strong>A&amp;B</strong></td>"))
        #expect(doc.html.contains("<td>条件: <strong>x &lt; y | z。</strong><br><strong>注意: &quot;重要&quot;</strong></td>"))

        // Plain Text: 装飾記号が一切含まれないこと
        #expect(doc.plainText.contains("A&B\t条件: x < y | z。 注意: \"重要\""))
        #expect(!doc.plainText.contains("**"))
        #expect(!doc.plainText.contains("<strong>"))
    }

    /// 段落・見出し・リスト・表（ヘッダー含む）のすべてでインラインコードが出力され、見出し・表ヘッダーの太字抑止および Plain Text 無装飾と整合することを検証する
    @Test("段落・見出し・リスト・表（ヘッダー含む）でのインラインコード出力と太字抑止")
    func rendersInlineCodeAcrossAllDocumentSections() {
        let blocks = [
            // 見出し: 太字（抑止対象）とインラインコード（出力対象）を含む
            RecognizedBlock(
                text: "設定 API の概要",
                boundingBox: CGRect(x: 0.05, y: 0.04, width: 0.50, height: 0.055),
                estimatedFontHeight: 0.055,
                boldRanges: [0..<2],
                inlineCodeRanges: [3..<6]
            ),
            // 段落: 太字とインラインコードが共存（重複範囲はインラインコード優先）
            RecognizedBlock(
                text: "重要: config.json を更新",
                boundingBox: CGRect(x: 0.05, y: 0.14, width: 0.55, height: 0.03),
                estimatedFontHeight: 0.03,
                boldRanges: [0..<3, 4..<15],
                inlineCodeRanges: [4..<15]
            ),
            // リスト: リスト記号除去後のインラインコードオフセット追従
            RecognizedBlock(
                text: "• ParserService の呼び出し",
                boundingBox: CGRect(x: 0.05, y: 0.22, width: 0.55, height: 0.03),
                estimatedFontHeight: 0.03,
                inlineCodeRanges: [2..<15]
            ),
            // 表ヘッダー（太字抑止・インラインコード出力）
            RecognizedBlock(
                text: "キー key",
                boundingBox: CGRect(x: 0.05, y: 0.34, width: 0.25, height: 0.03),
                estimatedFontHeight: 0.03,
                boldRanges: [0..<2],
                inlineCodeRanges: [3..<6]
            ),
            RecognizedBlock(
                text: "説明",
                boundingBox: CGRect(x: 0.45, y: 0.34, width: 0.20, height: 0.03),
                estimatedFontHeight: 0.03,
                boldRanges: [0..<2]
            ),
            // 表データ行
            RecognizedBlock(
                text: "timeout",
                boundingBox: CGRect(x: 0.05, y: 0.42, width: 0.25, height: 0.03),
                estimatedFontHeight: 0.03,
                inlineCodeRanges: [0..<7]
            ),
            RecognizedBlock(
                text: "既定は 30s です",
                boundingBox: CGRect(x: 0.45, y: 0.42, width: 0.30, height: 0.03),
                estimatedFontHeight: 0.03,
                inlineCodeRanges: [4..<7]
            )
        ]

        let doc = analyzer.analyze(blocks)

        // 見出し: 太字は付与されずインラインコードのみ反映
        #expect(doc.markdown.contains("## 設定 `API` の概要"))
        #expect(doc.html.contains("<h2>設定 <code>API</code> の概要</h2>"))

        // 段落: 太字とインラインコードが共存し、重複箇所はインラインコード優先
        #expect(doc.markdown.contains("**重要:** `config.json` を更新"))
        #expect(!doc.markdown.contains("**`config.json`**"))
        #expect(doc.html.contains("<p><strong>重要:</strong> <code>config.json</code> を更新</p>"))

        // リスト: マーカー除去後もオフセットが正確に追従
        #expect(doc.markdown.contains("- `ParserService` の呼び出し"))
        #expect(doc.html.contains("<li><code>ParserService</code> の呼び出し</li>"))

        // 表: ヘッダーの太字は抑止しつつインラインコードは出力、データ行も出力
        #expect(doc.markdown.contains("| キー `key` | 説明 |"))
        #expect(doc.markdown.contains("| `timeout` | 既定は `30s` です |"))
        #expect(doc.html.contains("<th>キー <code>key</code></th>"))
        #expect(doc.html.contains("<td><code>timeout</code></td>"))
        #expect(doc.html.contains("<td>既定は <code>30s</code> です</td>"))

        // Plain Text: 装飾記号が一切含まれないこと
        #expect(!doc.plainText.contains("`"))
        #expect(!doc.plainText.contains("**"))
        #expect(!doc.plainText.contains("<code>"))
    }

    /// インラインコード内のバッククォート・表パイプ文字・HTML 特殊文字エスケープと改行跨ぎ開閉が正しく処理されることを検証する
    @Test("インラインコードのバッククォート・パイプ・HTML エスケープおよび改行跨ぎ出力")
    func escapesSpecialCharactersInInlineCode() {
        let blocks = [
            // 段落: バッククォートを含むインラインコード（内部・先頭末尾両パターン）
            RecognizedBlock(
                text: "例: a`b と `c` を確認",
                boundingBox: CGRect(x: 0.05, y: 0.05, width: 0.70, height: 0.03),
                estimatedFontHeight: 0.03,
                inlineCodeRanges: [3..<6, 9..<12]
            ),
            // 表ヘッダー
            RecognizedBlock(
                text: "項目",
                boundingBox: CGRect(x: 0.05, y: 0.16, width: 0.20, height: 0.03),
                estimatedFontHeight: 0.03
            ),
            RecognizedBlock(
                text: "コード式",
                boundingBox: CGRect(x: 0.40, y: 0.16, width: 0.45, height: 0.03),
                estimatedFontHeight: 0.03
            ),
            // 表データ行（セル内複数行＋パイプ＋HTML特殊文字）
            RecognizedBlock(
                text: "条件",
                boundingBox: CGRect(x: 0.05, y: 0.24, width: 0.20, height: 0.03),
                estimatedFontHeight: 0.03
            ),
            RecognizedBlock(
                text: "a | b < c。",
                boundingBox: CGRect(x: 0.40, y: 0.24, width: 0.45, height: 0.03),
                estimatedFontHeight: 0.03,
                inlineCodeRanges: [0..<9]
            ),
            RecognizedBlock(
                text: "x & y",
                boundingBox: CGRect(x: 0.40, y: 0.28, width: 0.45, height: 0.03),
                estimatedFontHeight: 0.03,
                inlineCodeRanges: [0..<5]
            )
        ]

        let doc = analyzer.analyze(blocks)

        // CommonMark 準拠のバッククォートエスケープ
        #expect(doc.markdown.contains("例: ``a`b`` と `` `c` `` を確認"))
        #expect(doc.html.contains("例: <code>a`b</code> と <code>`c`</code> を確認"))

        // 表セル内のパイプエスケープ・改行跨ぎ・HTML エスケープ
        #expect(doc.markdown.contains("| 条件 | `a \\| b < c`。<br>`x & y` |"))
        #expect(doc.html.contains("<td><code>a | b &lt; c</code>。<br><code>x &amp; y</code></td>"))
    }

    /// ソフトラップ結合時のインラインコード追従および、隣接する別々のインラインコードブロックが誤融合されないことを検証する
    @Test("ソフトラップ結合時のインラインコード追従と隣接コードスパン非融合")
    func tracksInlineCodeAcrossSoftWrapAndKeepsAdjacentCodeSpansSeparate() {
        let blocks = [
            // 同一行の近接ブロックがそれぞれ別々のインラインコードを持つケース
            RecognizedBlock(
                text: "• alpha",
                boundingBox: CGRect(x: 0.05, y: 0.10, width: 0.18, height: 0.035),
                estimatedFontHeight: 0.035,
                inlineCodeRanges: [2..<7]
            ),
            RecognizedBlock(
                text: "beta の設定値を右端まで記述し",
                boundingBox: CGRect(x: 0.24, y: 0.10, width: 0.72, height: 0.035),
                estimatedFontHeight: 0.035,
                inlineCodeRanges: [0..<4]
            ),
            // ぶら下げインデントの折り返し継続行（継続行にもインラインコードあり）
            RecognizedBlock(
                text: "て gamma を適用する",
                boundingBox: CGRect(x: 0.08, y: 0.15, width: 0.35, height: 0.035),
                estimatedFontHeight: 0.035,
                inlineCodeRanges: [2..<7]
            )
        ]

        let doc = analyzer.analyze(blocks)

        // 別々のコードスパン `alpha` と `beta` はスペースを跨いで融合しないこと
        #expect(doc.markdown == "- `alpha` `beta` の設定値を右端まで記述して `gamma` を適用する")
        #expect(doc.html.contains("<li><code>alpha</code> <code>beta</code> の設定値を右端まで記述して <code>gamma</code> を適用する</li>"))
    }

    /// インラインコード背景チップの上下余白により 1 行目の枠高さが膨らみ 2 行目との高さ比が 0.68 未満（例: 0.62）になった場合でも、折り返し継続行が正しく結合されることを検証する
    @Test("インラインコード付き行からチップなし継続行への高さ差を含む折り返しリスト結合")
    func joinsWrappedListLineWhenInlineCodeInflatesFirstLineHeight() {
        let analyzer = LayoutAnalyzer()
        let blocks = [
            // 1 行目は背景チップの上下余白分だけバウンディングボックス高さが大きい（0.084）
            RecognizedBlock(
                text: "• app_default_profile（read_only）など共通設定の項目および",
                boundingBox: CGRect(x: 0.035, y: 0.10, width: 0.94, height: 0.084),
                estimatedFontHeight: 0.084,
                inlineCodeRanges: [2..<21, 22..<31]
            ),
            // 2 行目は日本語のみでチップなしのため枠高さが小さい（0.052、高さ比 = 0.052 / 0.084 ≈ 0.619）
            RecognizedBlock(
                text: "既定値を見直す",
                boundingBox: CGRect(x: 0.060, y: 0.20, width: 0.18, height: 0.052),
                estimatedFontHeight: 0.052
            ),
            RecognizedBlock(
                text: "• 既存の単体テストと出力形式の互換性を維持する",
                boundingBox: CGRect(x: 0.035, y: 0.34, width: 0.48, height: 0.055),
                estimatedFontHeight: 0.055
            )
        ]

        let doc = analyzer.analyze(blocks)

        // 2 行目が別段落 <p> に分離されず、同一の箇条書き項目へ結合されること
        #expect(doc.markdown == """
        - `app_default_profile`（`read_only`）など共通設定の項目および既定値を見直す
        - 既存の単体テストと出力形式の互換性を維持する
        """)
        #expect(!doc.html.contains("<p>"))
    }

    /// 同一行上で大きく重なり合う重複認識ブロックが二重出力されず、複数列テーブルの別列ブロックは保持されることを検証する
    @Test("同一行の重複認識ブロック抑止と複数列テーブルの保持")
    func deduplicatesOverlappingLineBlocksWithoutAffectingTableColumns() {
        let blocks = [
            // 行全体をカバーするブロックと、その末尾領域に完全に包含される重複ブロック
            RecognizedBlock(
                text: "• ConfigStore.defaultProfile (500x500pt) の変更",
                boundingBox: CGRect(x: 0.01, y: 0.06, width: 0.96, height: 0.05),
                estimatedFontHeight: 0.05,
                inlineCodeRanges: [2..<28, 30..<39]
            ),
            RecognizedBlock(
                text: "(500x500pt) の変更",
                boundingBox: CGRect(x: 0.65, y: 0.055, width: 0.31, height: 0.052),
                estimatedFontHeight: 0.052,
                inlineCodeRanges: [1..<10]
            ),
            // 通常の 2 列テーブル（互いに水平重なりなし）
            RecognizedBlock(
                text: "名前",
                boundingBox: CGRect(x: 0.05, y: 0.25, width: 0.20, height: 0.04),
                estimatedFontHeight: 0.04
            ),
            RecognizedBlock(
                text: "値",
                boundingBox: CGRect(x: 0.50, y: 0.25, width: 0.20, height: 0.04),
                estimatedFontHeight: 0.04
            ),
            RecognizedBlock(
                text: "mode",
                boundingBox: CGRect(x: 0.05, y: 0.33, width: 0.20, height: 0.04),
                estimatedFontHeight: 0.04,
                inlineCodeRanges: [0..<4]
            ),
            RecognizedBlock(
                text: "auto",
                boundingBox: CGRect(x: 0.50, y: 0.33, width: 0.20, height: 0.04),
                estimatedFontHeight: 0.04,
                inlineCodeRanges: [0..<4]
            )
        ]

        let doc = analyzer.analyze(blocks)

        // 重複ブロックが除外され二重出力されないこと
        #expect(doc.markdown.contains("- `ConfigStore.defaultProfile` (`500x500pt`) の変更"))
        #expect(!doc.markdown.contains("の変更 (`500x500pt`)"))
        // テーブルの 2 列はどちらも保持されていること
        #expect(doc.metadata.tableCount == 1)
        #expect(doc.markdown.contains("| `mode` | `auto` |"))
    }
}
