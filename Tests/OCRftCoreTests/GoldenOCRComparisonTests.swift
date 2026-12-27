import Foundation
import Testing
@testable import OCRftCore

/// 実画像を VisionOCRService → LayoutAnalyzer へ通し、期待される Markdown / HTML と比較するゴールデンテストスイート
@Suite("画像入力ゴールデンテスト（Markdown / HTML 比較）")
struct GoldenOCRComparisonTests {
    /// Fixtures 配下の全テストケースを自動検出し、OCR・構造化結果が expected.md / expected.html と完全一致することを検証する
    @Test("Fixtures 配下の全ケースで Markdown / HTML 出力が期待値と一致する")
    func compareAllBundledFixtures() async throws {
        let rootURL = try GoldenFixtureLoader.bundledFixturesRootURL()
        let fixtureCases = try GoldenFixtureLoader.loadAllCases(in: rootURL)
        let analyzer = LayoutAnalyzer()

        for fixtureCase in fixtureCases {
            let imageData = try Data(contentsOf: fixtureCase.imageURL)
            let ocrService = fixtureCase.config.makeOCRService()
            let blocks = try await ocrService.recognizeText(
                from: imageData,
                recognitionLanguages: fixtureCase.config.effectiveOverrideLanguages()
            )
            let document = analyzer.analyze(blocks)

            let ignoreOCRSpacing = fixtureCase.config.ignoreOCRSpacingDifferences ?? false
            let ignoreASCIICase = fixtureCase.config.ignoreASCIICaseDifferences ?? false
            let markdownDiff = GoldenOutputComparator.compare(
                caseName: fixtureCase.name,
                formatName: "markdown",
                expected: fixtureCase.expectedMarkdown,
                actual: document.markdown,
                ignoreOCRSpacingDifferences: ignoreOCRSpacing,
                ignoreASCIICaseDifferences: ignoreASCIICase
            )
            #expect(markdownDiff == nil, Comment(rawValue: markdownDiff ?? ""))

            let htmlDiff = GoldenOutputComparator.compare(
                caseName: fixtureCase.name,
                formatName: "html",
                expected: fixtureCase.expectedHTML,
                actual: document.html,
                ignoreOCRSpacingDifferences: ignoreOCRSpacing,
                ignoreASCIICaseDifferences: ignoreASCIICase
            )
            #expect(htmlDiff == nil, Comment(rawValue: htmlDiff ?? ""))
        }
    }
}

/// ゴールデンテストのフィクスチャ検出・規約違反ハンドリング・正規化および行差分出力を検証する単体テストスイート
@Suite("ゴールデンテスト基盤（ローダー・差分比較）単体検証")
struct GoldenFixtureInfrastructureTests {
    /// テスト用の一時ディレクトリを作成し、処理終了後に確実に削除するヘルパー関数
    /// - Parameter body: 一時ディレクトリ URL を受け取るテスト処理クロージャ
    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OCRftGoldenTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try body(tempDir)
    }

    /// 正常な複数ケース（大文字拡張子・config.json 有無・隠しディレクトリや直下ファイル混在）が昇順で正しく読み込まれることを検証する
    @Test("フィクスチャ自動検出・昇順ソート・隠し項目除外・config.json 解決")
    func loadsValidCasesInSortedOrderAndIgnoresNonCaseEntries() throws {
        try withTemporaryDirectory { rootURL in
            // Fixtures 直下の README.md と隠しディレクトリは無視されること
            try Data("# README".utf8).write(to: rootURL.appendingPathComponent("README.md"))
            let hiddenDir = rootURL.appendingPathComponent(".hidden_case", isDirectory: true)
            try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)

            // ケース B（大文字拡張子・config.json あり）
            let caseB = rootURL.appendingPathComponent("b_case", isDirectory: true)
            try FileManager.default.createDirectory(at: caseB, withIntermediateDirectories: true)
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: caseB.appendingPathComponent("INPUT.PNG"))
            try Data("# Title B\n".utf8).write(to: caseB.appendingPathComponent("expected.md"))
            try Data("<h1>Title B</h1>\n".utf8).write(to: caseB.appendingPathComponent("expected.html"))
            let configJSON = #"{"recognitionLanguages":["en-US"],"usesLanguageCorrection":false}"#
            try Data(configJSON.utf8).write(to: caseB.appendingPathComponent("config.json"))

            // ケース A（config.json なし・既定値フォールバック）
            let caseA = rootURL.appendingPathComponent("a_case", isDirectory: true)
            try FileManager.default.createDirectory(at: caseA, withIntermediateDirectories: true)
            try Data([0xFF, 0xD8, 0xFF]).write(to: caseA.appendingPathComponent("input.jpg"))
            try Data("Text A".utf8).write(to: caseA.appendingPathComponent("expected.md"))
            try Data("<p>Text A</p>".utf8).write(to: caseA.appendingPathComponent("expected.html"))

            let loaded = try GoldenFixtureLoader.loadAllCases(in: rootURL)
            #expect(loaded.map(\.name) == ["a_case", "b_case"])

            // ケース A は既定設定が適用されること
            let serviceA = loaded[0].config.makeOCRService()
            #expect(serviceA.recognitionLanguages == ["ja-JP", "en-US"])
            #expect(serviceA.usesLanguageCorrection == true)
            #expect(loaded[0].config.effectiveOverrideLanguages() == nil)

            // ケース B は config.json の上書き設定が適用されること
            let serviceB = loaded[1].config.makeOCRService()
            #expect(serviceB.recognitionLanguages == ["en-US"])
            #expect(serviceB.usesLanguageCorrection == false)
            #expect(loaded[1].config.effectiveOverrideLanguages() == ["en-US"])
        }
    }

    /// recognitionLanguages が空配列の場合に既定値へフォールバックされることを検証する
    @Test("config.json の空認識言語配列は既定値へフォールバックする")
    func emptyRecognitionLanguagesFallsBackToDefault() {
        let config = GoldenFixtureConfig(recognitionLanguages: [], usesLanguageCorrection: nil)
        let service = config.makeOCRService()

        #expect(service.recognitionLanguages == ["ja-JP", "en-US"])
        #expect(service.usesLanguageCorrection == true)
        #expect(config.effectiveOverrideLanguages() == nil)
    }

    /// ケースディレクトリが 0 件およびルートディレクトリ不在の場合に適切なエラーとなることを検証する
    @Test("Fixtures 不在およびケース 0 件のエラー検証")
    func missingDirectoryAndEmptyFixturesThrowErrors() throws {
        try withTemporaryDirectory { rootURL in
            // README.md のみでサブディレクトリが 0 件の場合は noFixtureCasesFound
            try Data("# Guide".utf8).write(to: rootURL.appendingPathComponent("README.md"))
            #expect(throws: GoldenFixtureError.noFixtureCasesFound(path: rootURL.path)) {
                _ = try GoldenFixtureLoader.loadAllCases(in: rootURL)
            }

            // 存在しないディレクトリの場合は fixturesDirectoryNotFound
            let nonexistent = rootURL.appendingPathComponent("does_not_exist", isDirectory: true)
            #expect(throws: GoldenFixtureError.fixturesDirectoryNotFound(path: nonexistent.path)) {
                _ = try GoldenFixtureLoader.loadAllCases(in: nonexistent)
            }
        }
    }

    /// expected.md または expected.html が欠損している場合にケース名とファイル名付きでエラーとなることを検証する
    @Test("expected.md / expected.html 欠損時のエラー検証")
    func missingExpectedFilesThrowError() throws {
        try withTemporaryDirectory { rootURL in
            let missingMD = rootURL.appendingPathComponent("missing_md", isDirectory: true)
            try FileManager.default.createDirectory(at: missingMD, withIntermediateDirectories: true)
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: missingMD.appendingPathComponent("input.png"))
            try Data("<p>ok</p>".utf8).write(to: missingMD.appendingPathComponent("expected.html"))

            #expect(throws: GoldenFixtureError.missingExpectedFile(caseName: "missing_md", fileName: "expected.md")) {
                _ = try GoldenFixtureLoader.loadCase(at: missingMD)
            }

            let missingHTML = rootURL.appendingPathComponent("missing_html", isDirectory: true)
            try FileManager.default.createDirectory(at: missingHTML, withIntermediateDirectories: true)
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: missingHTML.appendingPathComponent("input.png"))
            try Data("ok".utf8).write(to: missingHTML.appendingPathComponent("expected.md"))

            #expect(throws: GoldenFixtureError.missingExpectedFile(caseName: "missing_html", fileName: "expected.html")) {
                _ = try GoldenFixtureLoader.loadCase(at: missingHTML)
            }
        }
    }

    /// 入力画像が 0 件または複数件ある場合に適切なエラーとなることを検証する
    @Test("入力画像の欠損・重複時のエラー検証")
    func missingOrMultipleInputImagesThrowError() throws {
        try withTemporaryDirectory { rootURL in
            // 入力画像 0 件（対応外拡張子や別ファイル名のみ）
            let missingImage = rootURL.appendingPathComponent("no_image", isDirectory: true)
            try FileManager.default.createDirectory(at: missingImage, withIntermediateDirectories: true)
            try Data("dummy".utf8).write(to: missingImage.appendingPathComponent("other.png"))
            try Data("dummy".utf8).write(to: missingImage.appendingPathComponent("input.txt"))
            try Data("ok".utf8).write(to: missingImage.appendingPathComponent("expected.md"))
            try Data("<p>ok</p>".utf8).write(to: missingImage.appendingPathComponent("expected.html"))

            #expect(throws: GoldenFixtureError.missingInputImage(caseName: "no_image")) {
                _ = try GoldenFixtureLoader.loadCase(at: missingImage)
            }

            // 入力画像 2 件重複
            let duplicateImages = rootURL.appendingPathComponent("dup_images", isDirectory: true)
            try FileManager.default.createDirectory(at: duplicateImages, withIntermediateDirectories: true)
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: duplicateImages.appendingPathComponent("input.png"))
            try Data([0xFF, 0xD8, 0xFF]).write(to: duplicateImages.appendingPathComponent("input.jpg"))
            try Data("ok".utf8).write(to: duplicateImages.appendingPathComponent("expected.md"))
            try Data("<p>ok</p>".utf8).write(to: duplicateImages.appendingPathComponent("expected.html"))

            #expect(
                throws: GoldenFixtureError.multipleInputImages(
                    caseName: "dup_images",
                    fileNames: ["input.jpg", "input.png"]
                )
            ) {
                _ = try GoldenFixtureLoader.loadCase(at: duplicateImages)
            }
        }
    }

    /// 不正な JSON が config.json に含まれる場合に invalidConfigJSON エラーとなることを検証する
    @Test("不正な config.json に対するエラー検証")
    func invalidConfigJSONThrowsError() throws {
        try withTemporaryDirectory { rootURL in
            let badConfig = rootURL.appendingPathComponent("bad_config", isDirectory: true)
            try FileManager.default.createDirectory(at: badConfig, withIntermediateDirectories: true)
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: badConfig.appendingPathComponent("input.png"))
            try Data("ok".utf8).write(to: badConfig.appendingPathComponent("expected.md"))
            try Data("<p>ok</p>".utf8).write(to: badConfig.appendingPathComponent("expected.html"))
            try Data("{ invalid json".utf8).write(to: badConfig.appendingPathComponent("config.json"))

            var caughtInvalidConfig = false
            do {
                _ = try GoldenFixtureLoader.loadCase(at: badConfig)
            } catch GoldenFixtureError.invalidConfigJSON(let caseName, let reason) {
                caughtInvalidConfig = true
                #expect(caseName == "bad_config")
                #expect(!reason.isEmpty)
            }
            #expect(caughtInvalidConfig)
        }
    }

    /// 改行コード（CRLF / CR / LF）と末尾改行の正規化および不一致時の差分メッセージ生成を検証する
    @Test("改行正規化による完全一致判定と不一致時の行差分メッセージ出力")
    func comparatorNormalizesLineEndingsAndFormatsDiffOnMismatch() {
        // CRLF・CR・末尾改行差は正規化後に一致とみなされること
        let sameResult = GoldenOutputComparator.compare(
            caseName: "line_ending_case",
            formatName: "markdown",
            expected: "## 見出し\r\n\r\n本文テキスト\r\n\r\n",
            actual: "## 見出し\n\n本文テキスト\n"
        )
        #expect(sameResult == nil)

        // 不一致時はケース名・フォーマット名・期待/実測の行差分が含まれること
        let diffMessage = GoldenOutputComparator.compare(
            caseName: "sample_case",
            formatName: "html",
            expected: "<h2>タイトル</h2>\n<p>期待テキスト</p>\n",
            actual: "<h2>タイトル</h2>\n<p>実測テキスト</p>"
        )

        #expect(diffMessage != nil)
        if let diffMessage {
            #expect(diffMessage.contains("sample_case"))
            #expect(diffMessage.contains("html"))
            #expect(diffMessage.contains("- L002: <p>期待テキスト</p>"))
            #expect(diffMessage.contains("+ L002: <p>実測テキスト</p>"))
        }

        // ignoreOCRSpacingDifferences: true では境界半角スペース差を吸収し、装飾崩れは確実に検知すること
        let spacingMatch = GoldenOutputComparator.compare(
            caseName: "spacing_case",
            formatName: "markdown",
            expected: "- **操作性の維持：**クリック操作を安定させる\n- `A` / `B` の処理",
            actual: "- **操作性の維持：** クリック操作を安定させる\n- `A`/`B`の処理",
            ignoreOCRSpacingDifferences: true
        )
        #expect(spacingMatch == nil)

        let brokenDecoration = GoldenOutputComparator.compare(
            caseName: "spacing_case",
            formatName: "markdown",
            expected: "- **操作性の維持：**クリック操作を安定させる",
            actual: "- **操作性の維持**： クリック操作を安定させる",
            ignoreOCRSpacingDifferences: true
        )
        #expect(brokenDecoration != nil)

        // ignoreASCIICaseDifferences: true では ASCII 英字の大小文字差のみを吸収し、文字欠落や装飾崩れは確実に検知すること
        let caseMatch = GoldenOutputComparator.compare(
            caseName: "case_case",
            formatName: "markdown",
            expected: "- `ParserService` / `LayoutEngine` の変換処理",
            actual: "- `Parserservice` / `LayoutEngine` の変換処理",
            ignoreASCIICaseDifferences: true
        )
        #expect(caseMatch == nil)

        let missingCharMismatch = GoldenOutputComparator.compare(
            caseName: "case_case",
            formatName: "markdown",
            expected: "- `ParserService` / `LayoutEngine` の変換処理",
            actual: "- `ParserServic` / `LayoutEngine` の変換処理",
            ignoreASCIICaseDifferences: true
        )
        #expect(missingCharMismatch != nil)

        let caseSensitiveMismatch = GoldenOutputComparator.compare(
            caseName: "case_case",
            formatName: "markdown",
            expected: "- `ParserService`",
            actual: "- `Parserservice`",
            ignoreASCIICaseDifferences: false
        )
        #expect(caseSensitiveMismatch != nil)
    }
}
