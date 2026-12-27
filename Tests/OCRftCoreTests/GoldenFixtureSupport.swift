import Foundation
@testable import OCRftCore

/// フィクスチャごとの OCR 認識オプションを保持する設定モデル
struct GoldenFixtureConfig: Decodable, Equatable, Sendable {
    /// 上書き指定する認識言語コード一覧（省略または空配列時は既定値を使用）
    let recognitionLanguages: [String]?
    /// 言語補正の有効/無効（省略時は既定値 true を使用）
    let usesLanguageCorrection: Bool?
    /// OS バージョン間の OCR 出力における日本語・記号・インライン装飾境界の半角スペース差を正規化して比較するかどうか（既定は false）
    let ignoreOCRSpacingDifferences: Bool?
    /// OS バージョン間の OCR 出力における ASCII 英字の大文字・小文字差を正規化して比較するかどうか（既定は false）
    let ignoreASCIICaseDifferences: Bool?

    /// GoldenFixtureConfig を初期化する
    /// - Parameter recognitionLanguages: 認識言語コード一覧
    /// - Parameter usesLanguageCorrection: 言語補正の有効/無効
    /// - Parameter ignoreOCRSpacingDifferences: 境界スペース差を正規化して比較する場合は true
    /// - Parameter ignoreASCIICaseDifferences: ASCII 英字の大文字・小文字差を正規化して比較する場合は true
    /// - Returns: 初期化された GoldenFixtureConfig インスタンス
    init(
        recognitionLanguages: [String]? = nil,
        usesLanguageCorrection: Bool? = nil,
        ignoreOCRSpacingDifferences: Bool? = nil,
        ignoreASCIICaseDifferences: Bool? = nil
    ) {
        self.recognitionLanguages = recognitionLanguages
        self.usesLanguageCorrection = usesLanguageCorrection
        self.ignoreOCRSpacingDifferences = ignoreOCRSpacingDifferences
        self.ignoreASCIICaseDifferences = ignoreASCIICaseDifferences
    }

    /// 設定値に応じた VisionOCRService インスタンスを生成する
    /// - Returns: 構成済みの VisionOCRService インスタンス
    func makeOCRService() -> VisionOCRService {
        let defaultService = VisionOCRService()
        let languages: [String]
        if let recognitionLanguages, !recognitionLanguages.isEmpty {
            languages = recognitionLanguages
        } else {
            languages = defaultService.recognitionLanguages
        }
        let correction = usesLanguageCorrection ?? defaultService.usesLanguageCorrection
        return VisionOCRService(
            recognitionLanguages: languages,
            usesLanguageCorrection: correction
        )
    }

    /// recognizeText 呼び出し時に渡す上書き言語リストを返す
    /// - Returns: 非空の認識言語リスト（未指定または空配列の場合は nil）
    func effectiveOverrideLanguages() -> [String]? {
        guard let recognitionLanguages, !recognitionLanguages.isEmpty else {
            return nil
        }
        return recognitionLanguages
    }
}

/// 1 件分のゴールデンテストフィクスチャ情報を保持する構造体
struct GoldenFixtureCase: Equatable, Sendable {
    /// フィクスチャケース名（ディレクトリ名）
    let name: String
    /// ケースディレクトリの URL
    let directoryURL: URL
    /// 入力画像ファイルの URL
    let imageURL: URL
    /// 期待される Markdown 出力文字列
    let expectedMarkdown: String
    /// 期待される HTML 出力文字列
    let expectedHTML: String
    /// OCR 認識設定
    let config: GoldenFixtureConfig
}

/// ゴールデンテストフィクスチャの検出・読み込み時に発生する規約違反エラー
enum GoldenFixtureError: Error, LocalizedError, Equatable, Sendable {
    /// Fixtures ルートディレクトリが見つからない場合
    case fixturesDirectoryNotFound(path: String)
    /// Fixtures 配下に有効なテストケースディレクトリが 1 件も存在しない場合
    case noFixtureCasesFound(path: String)
    /// ケースディレクトリ内に対応する入力画像（input.<ext>）が存在しない場合
    case missingInputImage(caseName: String)
    /// ケースディレクトリ内に複数の入力画像（input.<ext>）が存在する場合
    case multipleInputImages(caseName: String, fileNames: [String])
    /// ケースディレクトリ内に必須の期待値ファイル（expected.md / expected.html）が存在しない場合
    case missingExpectedFile(caseName: String, fileName: String)
    /// config.json の JSON デコードに失敗した場合
    case invalidConfigJSON(caseName: String, reason: String)
    /// ファイルの読み込みに失敗した場合
    case unreadableFile(caseName: String, fileName: String, reason: String)

    /// テスト失敗時に表示される日本語のエラー説明文
    /// - Returns: ケース名と原因を含む説明文字列
    var errorDescription: String? {
        switch self {
        case .fixturesDirectoryNotFound(let path):
            return "Fixtures ディレクトリが見つかりません: \(path)"
        case .noFixtureCasesFound(let path):
            return "Fixtures ディレクトリ内にテストケースが 1 件も存在しません: \(path)"
        case .missingInputImage(let caseName):
            let extensions = GoldenFixtureLoader.supportedImageExtensions.sorted().joined(separator: ", ")
            return "ケース '\(caseName)' に入力画像（input.<ext>、対応拡張子: \(extensions)）が見つかりません。"
        case .multipleInputImages(let caseName, let fileNames):
            let joined = fileNames.joined(separator: ", ")
            return "ケース '\(caseName)' に入力画像が複数存在します（1 枚のみ配置してください）: \(joined)"
        case .missingExpectedFile(let caseName, let fileName):
            return "ケース '\(caseName)' に必須ファイル '\(fileName)' が存在しません。"
        case .invalidConfigJSON(let caseName, let reason):
            return "ケース '\(caseName)' の config.json の解析に失敗しました: \(reason)"
        case .unreadableFile(let caseName, let fileName, let reason):
            return "ケース '\(caseName)' のファイル '\(fileName)' の読み込みに失敗しました: \(reason)"
        }
    }
}

/// ゴールデンテストフィクスチャの検出と読み込みを担うローダー
enum GoldenFixtureLoader {
    /// 入力画像として認識する対応拡張子集合（小文字で比較）
    static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "tiff", "tif", "webp", "heic"
    ]
    /// 期待 Markdown ファイル名
    static let expectedMarkdownFileName = "expected.md"
    /// 期待 HTML ファイル名
    static let expectedHTMLFileName = "expected.html"
    /// 任意の認識設定ファイル名
    static let configFileName = "config.json"

    /// テストバンドルに同梱された Fixtures ルートディレクトリの URL を取得する
    /// - Returns: Fixtures ルートディレクトリの URL
    static func bundledFixturesRootURL() throws -> URL {
        guard let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            throw GoldenFixtureError.fixturesDirectoryNotFound(path: "Bundle.module/Fixtures")
        }
        return url
    }

    /// 指定ディレクトリ直下の全フィクスチャケースディレクトリを名前昇順で検出する
    /// - Parameter rootURL: Fixtures ルートディレクトリの URL
    /// - Returns: 検出されたケースディレクトリ URL の昇順配列
    static func discoverCaseDirectories(in rootURL: URL) throws -> [URL] {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: rootURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw GoldenFixtureError.fixturesDirectoryNotFound(path: rootURL.path)
        }

        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            )
        } catch {
            throw GoldenFixtureError.fixturesDirectoryNotFound(path: rootURL.path)
        }

        // 隠しファイル/隠しディレクトリ（'.' 始まり）および通常ファイルを除外し、ディレクトリのみ昇順で抽出する
        let caseDirectories = entries.filter { entryURL in
            let name = entryURL.lastPathComponent
            guard !name.hasPrefix(".") else {
                return false
            }
            let values = try? entryURL.resourceValues(forKeys: [.isDirectoryKey])
            return values?.isDirectory == true
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard !caseDirectories.isEmpty else {
            throw GoldenFixtureError.noFixtureCasesFound(path: rootURL.path)
        }

        return caseDirectories
    }

    /// 1 件分のケースディレクトリから入力画像・期待ファイル・設定を読み込む
    /// - Parameter directoryURL: ケースディレクトリの URL
    /// - Returns: 読み込まれた GoldenFixtureCase インスタンス
    static func loadCase(at directoryURL: URL) throws -> GoldenFixtureCase {
        let caseName = directoryURL.lastPathComponent
        let fileManager = FileManager.default

        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            )
        } catch {
            throw GoldenFixtureError.unreadableFile(
                caseName: caseName,
                fileName: caseName,
                reason: error.localizedDescription
            )
        }

        // ベース名 "input"（大文字小文字不問）かつ対応拡張子（大文字小文字不問）の通常ファイルを収集する
        let matchedImages = entries.filter { entryURL in
            let name = entryURL.lastPathComponent
            guard !name.hasPrefix(".") else {
                return false
            }
            let values = try? entryURL.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory != true else {
                return false
            }
            let baseName = entryURL.deletingPathExtension().lastPathComponent.lowercased()
            let ext = entryURL.pathExtension.lowercased()
            return baseName == "input" && supportedImageExtensions.contains(ext)
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard !matchedImages.isEmpty else {
            throw GoldenFixtureError.missingInputImage(caseName: caseName)
        }
        guard matchedImages.count == 1, let imageURL = matchedImages.first else {
            throw GoldenFixtureError.multipleInputImages(
                caseName: caseName,
                fileNames: matchedImages.map(\.lastPathComponent)
            )
        }

        let expectedMarkdown = try loadRequiredUTF8Text(
            in: directoryURL,
            caseName: caseName,
            fileName: expectedMarkdownFileName
        )
        let expectedHTML = try loadRequiredUTF8Text(
            in: directoryURL,
            caseName: caseName,
            fileName: expectedHTMLFileName
        )
        let config = try loadOptionalConfig(in: directoryURL, caseName: caseName)

        return GoldenFixtureCase(
            name: caseName,
            directoryURL: directoryURL,
            imageURL: imageURL,
            expectedMarkdown: expectedMarkdown,
            expectedHTML: expectedHTML,
            config: config
        )
    }

    /// 指定ルートディレクトリ配下のすべてのフィクスチャケースを読み込む
    /// - Parameter rootURL: Fixtures ルートディレクトリの URL
    /// - Returns: 読み込まれた全 GoldenFixtureCase の昇順配列
    static func loadAllCases(in rootURL: URL) throws -> [GoldenFixtureCase] {
        let directories = try discoverCaseDirectories(in: rootURL)
        return try directories.map { try loadCase(at: $0) }
    }

    /// ケースディレクトリ内の必須 UTF-8 テキストファイルを読み込む
    /// - Parameter directoryURL: ケースディレクトリの URL
    /// - Parameter caseName: ケース名
    /// - Parameter fileName: 読み込むファイル名
    /// - Returns: 読み込んだ UTF-8 文字列
    private static func loadRequiredUTF8Text(
        in directoryURL: URL,
        caseName: String,
        fileName: String
    ) throws -> String {
        let fileURL = directoryURL.appendingPathComponent(fileName)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw GoldenFixtureError.missingExpectedFile(caseName: caseName, fileName: fileName)
        }

        do {
            return try String(contentsOf: fileURL, encoding: .utf8)
        } catch {
            throw GoldenFixtureError.unreadableFile(
                caseName: caseName,
                fileName: fileName,
                reason: error.localizedDescription
            )
        }
    }

    /// ケースディレクトリ内の任意設定ファイル config.json を読み込む
    /// - Parameter directoryURL: ケースディレクトリの URL
    /// - Parameter caseName: ケース名
    /// - Returns: デコードされた GoldenFixtureConfig（ファイル未配置時は既定設定）
    private static func loadOptionalConfig(
        in directoryURL: URL,
        caseName: String
    ) throws -> GoldenFixtureConfig {
        let configURL = directoryURL.appendingPathComponent(configFileName)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: configURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return GoldenFixtureConfig()
        }

        let data: Data
        do {
            data = try Data(contentsOf: configURL)
        } catch {
            throw GoldenFixtureError.unreadableFile(
                caseName: caseName,
                fileName: configFileName,
                reason: error.localizedDescription
            )
        }

        do {
            return try JSONDecoder().decode(GoldenFixtureConfig.self, from: data)
        } catch {
            throw GoldenFixtureError.invalidConfigJSON(
                caseName: caseName,
                reason: error.localizedDescription
            )
        }
    }
}

/// 期待出力と実測出力の正規化・完全一致判定・行差分フォーマットを行うコンパレータ
enum GoldenOutputComparator {
    /// 改行コード（CRLF / CR → LF）を統一し、末尾の余分な改行を除去する
    /// - Parameter text: 正規化対象の文字列
    /// - Returns: 正規化済みの文字列
    static func normalize(_ text: String) -> String {
        var normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        while normalized.hasSuffix("\n") {
            normalized.removeLast()
        }
        return normalized
    }

    /// OS バージョン間の Apple Vision 出力で揺れやすい「日本語・記号・インライン装飾タグ境界の半角スペース有無」を正規化する
    /// - Parameter text: 改行正規化済みの文字列
    /// - Returns: 境界の非本質的な半角スペース差を統一した文字列
    static func normalizeOCRSpacing(_ text: String) -> String {
        text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let raw = String(line)
                // 行頭インデント（HTML の 2 スペースインデントやリスト記号 `- `）は構造として厳密に保持する
                let leadingSpaces = raw.prefix(while: { $0 == " " })
                let body = String(raw.dropFirst(leadingSpaces.count))

                let listPrefix: String
                let content: String
                if body.hasPrefix("- ") {
                    listPrefix = "- "
                    content = String(body.dropFirst(2))
                } else {
                    listPrefix = ""
                    content = body
                }

                // 記号・全角文字・インライン装飾境界に隣接する任意半角スペース差を吸収する
                var normalized = content
                    .replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
                    .replacingOccurrences(of: #" ?([/／（）「」『』【】：:、。]) ?"#, with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: #" ?(`|</?code>|</?strong>|\*\*) ?"#, with: "$1", options: .regularExpression)
                // 連続スペースが残っていれば 1 つへ畳み込む
                normalized = normalized.replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
                return String(leadingSpaces) + listPrefix + normalized
            }
            .joined(separator: "\n")
    }

    /// OS バージョン間の Apple Vision 出力で揺れやすい ASCII 英大文字（A〜Z）のみを小文字へ統一する
    /// - Parameter text: 正規化対象の文字列
    /// - Returns: ASCII 英大文字を小文字へ正規化した文字列
    static func normalizeASCIICase(_ text: String) -> String {
        var result = String()
        result.unicodeScalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x41 && scalar.value <= 0x5A,
               let lowered = UnicodeScalar(scalar.value + 0x20) {
                result.unicodeScalars.append(lowered)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// 期待文字列と実測文字列を正規化後に完全一致比較し、不一致時のみ差分メッセージを返す
    /// - Parameter caseName: フィクスチャケース名
    /// - Parameter formatName: 出力フォーマット名（例: "markdown" / "html"）
    /// - Parameter expected: 期待値文字列
    /// - Parameter actual: 実測値文字列
    /// - Parameter ignoreOCRSpacingDifferences: OS 間の非本質的な境界スペース差を正規化して比較する場合は true
    /// - Parameter ignoreASCIICaseDifferences: OS 間の ASCII 英字の大文字・小文字差を正規化して比較する場合は true
    /// - Returns: 一致時は nil、不一致時はケース名・フォーマット名・行差分を含むメッセージ
    static func compare(
        caseName: String,
        formatName: String,
        expected: String,
        actual: String,
        ignoreOCRSpacingDifferences: Bool = false,
        ignoreASCIICaseDifferences: Bool = false
    ) -> String? {
        var normalizedExpected = normalize(expected)
        var normalizedActual = normalize(actual)
        if ignoreOCRSpacingDifferences {
            normalizedExpected = normalizeOCRSpacing(normalizedExpected)
            normalizedActual = normalizeOCRSpacing(normalizedActual)
        }
        if ignoreASCIICaseDifferences {
            normalizedExpected = normalizeASCIICase(normalizedExpected)
            normalizedActual = normalizeASCIICase(normalizedActual)
        }
        if normalizedExpected == normalizedActual {
            return nil
        }

        let diff = formatLineDiff(expected: normalizedExpected, actual: normalizedActual)
        return """
        ゴールデン出力が一致しません（ケース: \(caseName) / フォーマット: \(formatName)）
        --- expected (\(formatName))
        +++ actual (\(formatName))
        \(diff)
        """
    }

    /// 期待値と実測値の行単位差分を unified diff 風の文字列に整形する
    /// - Parameter expected: 正規化済みの期待値文字列
    /// - Parameter actual: 正規化済みの実測値文字列
    /// - Returns: 行番号と +/- 記号付きの差分文字列
    static func formatLineDiff(expected: String, actual: String) -> String {
        let expectedLines = expected.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let actualLines = actual.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        // CollectionDifference を用いて削除行・挿入行のインデックスを特定し、行順に並べて出力する
        let difference = actualLines.difference(from: expectedLines)
        var removedIndices: Set<Int> = []
        var insertionsByOffset: [Int: [String]] = [:]

        for change in difference {
            switch change {
            case .remove(let offset, _, _):
                removedIndices.insert(offset)
            case .insert(let offset, let element, _):
                insertionsByOffset[offset, default: []].append(element)
            }
        }

        var outputLines: [String] = []
        var expectedIndex = 0
        var actualIndex = 0

        while expectedIndex < expectedLines.count || actualIndex < actualLines.count {
            if expectedIndex < expectedLines.count, removedIndices.contains(expectedIndex) {
                outputLines.append(String(format: "- L%03d: %@", expectedIndex + 1, expectedLines[expectedIndex]))
                expectedIndex += 1
            } else if actualIndex < actualLines.count,
                      let inserted = insertionsByOffset[actualIndex],
                      !inserted.isEmpty {
                for line in inserted {
                    outputLines.append(String(format: "+ L%03d: %@", actualIndex + 1, line))
                }
                insertionsByOffset.removeValue(forKey: actualIndex)
                actualIndex += 1
            } else if expectedIndex < expectedLines.count && actualIndex < actualLines.count {
                outputLines.append(String(format: "  L%03d: %@", expectedIndex + 1, expectedLines[expectedIndex]))
                expectedIndex += 1
                actualIndex += 1
            } else if expectedIndex < expectedLines.count {
                outputLines.append(String(format: "- L%03d: %@", expectedIndex + 1, expectedLines[expectedIndex]))
                expectedIndex += 1
            } else {
                outputLines.append(String(format: "+ L%03d: %@", actualIndex + 1, actualLines[actualIndex]))
                actualIndex += 1
            }
        }

        return outputLines.joined(separator: "\n")
    }
}
