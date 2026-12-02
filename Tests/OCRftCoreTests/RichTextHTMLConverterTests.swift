import Testing
@testable import OCRftCore

/// RichTextHTMLConverter の HTML → Markdown 逆変換および HTML クリーンアップを検証するテストスイート
@Suite("RichTextHTMLConverter 逆変換・クリーンアップ検証")
struct RichTextHTMLConverterTests {
    /// テスト対象の RichTextHTMLConverter インスタンス
    private let converter = RichTextHTMLConverter()
    /// ラウンドトリップ検証用の PreviewHTMLBuilder インスタンス
    private let previewBuilder = PreviewHTMLBuilder()

    /// 見出し・段落・改行・水平線・引用・コードブロックが Markdown へ正確に逆変換されることを検証する
    @Test("見出し・段落・改行・水平線・引用・コードブロックの逆変換")
    func convertBlockElementsToMarkdown() {
        let html = """
        <div id="ocrft-editor" contenteditable="true">
          <h1>大見出し</h1>
          <h2>中見出し</h2>
          <h3>小見出し</h3>
          <p>1行目のテキスト<br>2行目のテキスト</p>
          <hr>
          <blockquote><p>引用の1行目<br>引用の2行目</p></blockquote>
          <pre><code>let x = 1 &lt; 2 &amp;&amp; 3 &gt; 1</code></pre>
        </div>
        """

        let markdown = converter.convertHTMLToMarkdown(html)

        let expected = """
        # 大見出し

        ## 中見出し

        ### 小見出し

        1行目のテキスト
        2行目のテキスト

        ---

        > 引用の1行目
        > 引用の2行目

        ```
        let x = 1 < 2 && 3 > 1
        ```
        """
        #expect(markdown == expected)
    }

    /// 太字・斜体・取り消し線・インラインコード・安全リンクおよび危険リンクの無害化が逆変換されることを検証する
    @Test("インライン装飾・安全リンク・危険スキーム除去の逆変換")
    func convertInlineFormattingAndLinksToMarkdown() {
        let html = """
        <p><strong>太字</strong>と<b>B太字</b>と<em>斜体</em>と<i>I斜体</i>と<strong><em>両方</em></strong>と<del>打消</del>と<s>S打消</s>と<code>code &lt;tag&gt;</code>と<a href="https://example.com/docs">公式</a>と<a href="javascript:alert(1)">危険</a></p>
        """

        let markdown = converter.convertHTMLToMarkdown(html)

        #expect(markdown.contains("**太字**"))
        #expect(markdown.contains("**B太字**"))
        #expect(markdown.contains("*斜体*"))
        #expect(markdown.contains("*I斜体*"))
        #expect(markdown.contains("***両方***"))
        #expect(markdown.contains("~~打消~~"))
        #expect(markdown.contains("~~S打消~~"))
        #expect(markdown.contains("`code <tag>`"))
        #expect(markdown.contains("[公式](https://example.com/docs)"))
        #expect(!markdown.contains("javascript:alert"))
        #expect(markdown.contains("危険"))
    }

    /// 箇条書きリスト・番号付きリストおよびネスト構造がインデント付き Markdown リストへ逆変換されることを検証する
    @Test("箇条書き・番号付き・ネストリストの逆変換")
    func convertNestedListsToMarkdown() {
        let html = """
        <ul>
          <li>親項目A<ul><li>子項目A1</li><li>子項目A2</li></ul></li>
          <li>親項目B</li>
        </ul>
        <ol>
          <li>手順1</li>
          <li>手順2</li>
        </ol>
        """

        let markdown = converter.convertHTMLToMarkdown(html)

        let expected = """
        - 親項目A
          - 子項目A1
          - 子項目A2
        - 親項目B

        1. 手順1
        2. 手順2
        """
        #expect(markdown == expected)
    }

    /// GFM テーブル（.table-wrapper 付き・列揃え・セル内改行・パイプエスケープ）が正確に逆変換されることを検証する
    @Test("GFM テーブル（列揃え・セル内改行・パイプエスケープ）の逆変換")
    func convertTableWithAlignmentAndEscapesToMarkdown() {
        let originalMarkdown = """
        | 項目 | 値\\|備考 | 金額 |
        | :--- | :---: | ---: |
        | リンゴ | 青森産<br>特選 | 300 |
        | ミカン | 愛媛産 | 200 |
        """

        let renderedBody = previewBuilder.convertMarkdownToHTML(originalMarkdown)
        let roundTripped = converter.convertHTMLToMarkdown(renderedBody)

        #expect(roundTripped == originalMarkdown)
    }

    /// contenteditable 編集で生じる div 改行・ゼロ幅スペース・バッククォート衝突コードが安全に変換されることを検証する
    @Test("contenteditable の div 改行・ゼロ幅スペース・バッククォート含むコードの変換")
    func convertContentEditableQuirksToMarkdown() {
        let html = """
        <p>先頭\u{200B}テキスト</p>
        <div>2段落目</div>
        <div><br></div>
        <p>インライン <code>a`b</code> とコードブロック</p>
        <pre><code>```swift
        print("hi")
        ```</code></pre>
        """

        let markdown = converter.convertHTMLToMarkdown(html)

        #expect(markdown.contains("先頭テキスト"))
        #expect(!markdown.contains("\u{200B}"))
        #expect(markdown.contains("2段落目"))
        #expect(markdown.contains("``a`b``"))
        #expect(markdown.contains("````\n```swift\nprint(\"hi\")\n```\n````"))
    }

    /// cleanHTMLFragment が補助ラッパー・エディタ属性・危険要素を除去しつつ正当な HTML 構造を保持することを検証する
    @Test("HTML クリーンアップ（補助ラッパー・属性・危険要素除去と正当構造保持）")
    func cleanHTMLFragmentRemovesWrapperEditorAttributesAndDangerousContent() {
        let dirtyHTML = """
        <div id="ocrft-editor" class="ocrft-editor" contenteditable="true" spellcheck="false" data-ocrft-state="dirty">
          <h2 onclick="alert(1)">請求書\u{200B}</h2>
          <p><b>重要</b>と<i>補足</i>と<s>旧価格</s>と<a href="https://example.com" onclick="evil()">詳細</a>と<a href="javascript:alert(2)">無効リンク</a></p>
          <script>alert('xss')</script>
          <div class="table-wrapper"><table><thead><tr><th style="text-align: right;">金額</th></tr></thead><tbody><tr><td style="text-align: right;">1,200</td></tr></tbody></table></div>
        </div>
        """

        let cleaned = converter.cleanHTMLFragment(dirtyHTML)

        #expect(!cleaned.contains("ocrft-editor"))
        #expect(!cleaned.contains("contenteditable"))
        #expect(!cleaned.contains("spellcheck"))
        #expect(!cleaned.contains("data-ocrft-"))
        #expect(!cleaned.contains("table-wrapper"))
        #expect(!cleaned.contains("<script"))
        #expect(!cleaned.contains("onclick="))
        #expect(!cleaned.contains("javascript:alert"))
        #expect(!cleaned.contains("\u{200B}"))
        #expect(cleaned.contains("<h2>請求書</h2>"))
        #expect(cleaned.contains("<strong>重要</strong>"))
        #expect(cleaned.contains("<em>補足</em>"))
        #expect(cleaned.contains("<del>旧価格</del>"))
        #expect(cleaned.contains("<a href=\"https://example.com\">詳細</a>"))
        #expect(cleaned.contains("無効リンク"))
        #expect(cleaned.contains("<table><thead><tr><th style=\"text-align: right;\">金額</th></tr></thead><tbody><tr><td style=\"text-align: right;\">1,200</td></tr></tbody></table>"))
    }
}
