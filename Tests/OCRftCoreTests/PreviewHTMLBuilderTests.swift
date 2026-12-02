import Testing
@testable import OCRftCore

/// PreviewHTMLBuilder の Markdown → HTML 変換・HTML サニタイズ・CSP/CSS 生成を検証するテストスイート
@Suite("PreviewHTMLBuilder 変換・サニタイズ検証")
struct PreviewHTMLBuilderTests {
    /// テスト対象の PreviewHTMLBuilder インスタンス
    private let builder = PreviewHTMLBuilder()

    /// GFM テーブル（列揃え・エスケープ済みパイプ・セル内 `<br>` を含む）が横スクロール対応の HTML テーブルへ変換されることを検証する
    @Test("GFM テーブル（列揃え・エスケープパイプ・セル内改行）の変換")
    func convertMarkdownTableWithEscapedPipesAndLineBreaks() {
        let markdown = """
        | 項目 | 値\\|備考 | 金額 |
        | :--- | :---: | ---: |
        | リンゴ | 青森産<br>特選 | 300 |
        | ミカン | 愛媛産 | 200 |
        """

        let html = builder.convertMarkdownToHTML(markdown)

        #expect(html.contains("<div class=\"table-wrapper\"><table>"))
        #expect(html.contains("<th style=\"text-align: left;\">項目</th>"))
        #expect(html.contains("<th style=\"text-align: center;\">値|備考</th>"))
        #expect(html.contains("<th style=\"text-align: right;\">金額</th>"))
        #expect(html.contains("<td style=\"text-align: center;\">青森産<br>特選</td>"))
        #expect(html.contains("<td style=\"text-align: right;\">300</td>"))
        #expect(html.contains("</table></div>"))
    }

    /// 見出し・段落・改行・水平線・引用・フェンスコードブロックが正しく HTML 化されることを検証する
    @Test("見出し・段落・水平線・引用・フェンスコードブロックの変換")
    func convertMarkdownBlockElements() {
        let markdown = """
        # タイトル
        ## セクション見出し

        1行目の本文
        2行目の本文

        ---

        > 引用テキスト
        > 2行目の引用

        ```html
        <div class="sample">Hello</div>
        ```
        """

        let html = builder.convertMarkdownToHTML(markdown)

        #expect(html.contains("<h1>タイトル</h1>"))
        #expect(html.contains("<h2>セクション見出し</h2>"))
        #expect(html.contains("<p>1行目の本文<br>2行目の本文</p>"))
        #expect(html.contains("<hr>"))
        #expect(html.contains("<blockquote><p>引用テキスト<br>2行目の引用</p></blockquote>"))
        #expect(html.contains("<pre><code>&lt;div class=&quot;sample&quot;&gt;Hello&lt;/div&gt;</code></pre>"))
    }

    /// 箇条書きリスト・番号付きリストおよびネスト構造が適切にレンダリングされることを検証する
    @Test("箇条書き・番号付き・ネストリストの変換")
    func convertMarkdownNestedLists() {
        let markdown = """
        - 親項目A
          - 子項目A1
          - 子項目A2
        - 親項目B

        1. 手順1
        2. 手順2
        """

        let html = builder.convertMarkdownToHTML(markdown)

        #expect(html.contains("<ul><li>親項目A<ul><li>子項目A1</li><li>子項目A2</li></ul></li><li>親項目B</li></ul>"))
        #expect(html.contains("<ol><li>手順1</li><li>手順2</li></ol>"))
    }

    /// インライン装飾・安全リンク・危険なスキームや生スクリプトタグの無害化を検証する
    @Test("インライン装飾および XSS 対策（危険リンク・生タグのエスケープ）")
    func convertMarkdownInlineFormattingAndXSSProtection() {
        let markdown = """
        **太字** と *斜体* と ***両方*** と ~~打消~~ と `code <tag>` と [安全リンク](https://example.com) と [危険リンク](javascript:alert(1)) と <script>alert(1)</script>
        """

        let html = builder.convertMarkdownToHTML(markdown)

        #expect(html.contains("<strong>太字</strong>"))
        #expect(html.contains("<em>斜体</em>"))
        #expect(html.contains("<strong><em>両方</em></strong>"))
        #expect(html.contains("<del>打消</del>"))
        #expect(html.contains("<code>code &lt;tag&gt;</code>"))
        #expect(html.contains("<a href=\"https://example.com\">安全リンク</a>"))
        #expect(!html.contains("javascript:alert(1)"))
        #expect(html.contains("危険リンク"))
        #expect(!html.contains("<script>"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
    }

    /// HTML 形式のサニタイズでスクリプト・危険タグ・イベント属性が除去され、正当なテーブルに横スクロールラッパーが付与されることを検証する
    @Test("HTML 形式のサニタイズ・CSP/CSS 適用・テーブルラッパー付与")
    func buildHTMLDocumentSanitizesDangerousElementsAndWrapsTables() {
        let rawHTML = """
        <h2 onclick="alert(1)">請求書</h2>
        <script>alert('xss')</script>
        <iframe src="https://evil.example"></iframe>
        <a href="javascript:alert(2)">リンク</a>
        <table><thead><tr><th>品名</th><th>価格</th></tr></thead><tbody><tr><td>本</td><td>1000</td></tr></tbody></table>
        """

        let document = builder.buildDocument(content: rawHTML, format: .html)

        #expect(document.contains(PreviewHTMLBuilder.contentSecurityPolicy))
        #expect(document.contains("@media (prefers-color-scheme: dark)"))
        #expect(document.contains("overflow-x: auto"))
        #expect(document.contains("<h2>請求書</h2>"))
        #expect(document.contains("<div class=\"table-wrapper\"><table>"))
        #expect(document.contains("</table></div>"))
        #expect(!document.contains("<script"))
        #expect(!document.contains("<iframe"))
        #expect(!document.contains("onclick="))
        #expect(!document.contains("javascript:alert"))
        #expect(!document.contains("contenteditable"))
    }

    /// 編集可能モード（editable: true）で contenteditable コンテナが付与されつつ CSP・サニタイズが維持されることを検証する
    @Test("編集可能プレビュー HTML 生成および安全リンク URL 判定")
    func buildEditablePreviewDocumentAndValidateSafeLinkURLs() {
        let editableDoc = builder.buildDocument(
            content: "## 見出し\n\n本文テキスト",
            format: .markdown,
            editable: true
        )

        #expect(editableDoc.contains(PreviewHTMLBuilder.contentSecurityPolicy))
        #expect(editableDoc.contains("id=\"ocrft-editor\""))
        #expect(editableDoc.contains("contenteditable=\"true\""))
        #expect(editableDoc.contains("<h2>見出し</h2>"))
        #expect(editableDoc.contains("<p>本文テキスト</p>"))

        // 安全スキーム判定
        #expect(PreviewHTMLBuilder.isSafeLinkURL("https://example.com"))
        #expect(PreviewHTMLBuilder.isSafeLinkURL("http://example.com/path"))
        #expect(PreviewHTMLBuilder.isSafeLinkURL("mailto:test@example.com"))
        #expect(PreviewHTMLBuilder.isSafeLinkURL("#section-1"))
        #expect(PreviewHTMLBuilder.isSafeLinkURL("/docs/guide"))
        #expect(PreviewHTMLBuilder.isSafeLinkURL("relative/page.html"))

        // 危険・無効スキーム拒否
        #expect(!PreviewHTMLBuilder.isSafeLinkURL(""))
        #expect(!PreviewHTMLBuilder.isSafeLinkURL("   "))
        #expect(!PreviewHTMLBuilder.isSafeLinkURL("javascript:alert(1)"))
        #expect(!PreviewHTMLBuilder.isSafeLinkURL("JAVASCRIPT:void(0)"))
        #expect(!PreviewHTMLBuilder.isSafeLinkURL("vbscript:msgbox(1)"))
        #expect(!PreviewHTMLBuilder.isSafeLinkURL("data:text/html,<script>alert(1)</script>"))
    }
}
