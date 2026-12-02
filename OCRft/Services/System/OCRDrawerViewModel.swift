import AppKit
import Foundation
import Observation
import OCRftCore
import UniformTypeIdentifiers

/// 出力テキストエリアの表示モード（ソース編集 / レンダリングプレビュー）を表す列挙型
enum OutputViewMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// 等幅テキストエディタによるソース編集表示
    case source
    /// Markdown / HTML のレンダリング結果プレビュー表示
    case preview

    /// Identifiable 準拠のための一意識別子
    /// - Returns: モードの rawValue 文字列
    var id: String { rawValue }
}

/// DrawerView の状態管理および OCR 解析・フォーマット切替・クリップボード操作を統括する ViewModel
@MainActor
@Observable
final class OCRDrawerViewModel {
    /// 言語切替時に現在言語へ即時再描画できるようフッターステータスを構造化表現する列挙型
    private enum StatusState: Equatable {
        /// 初期状態・クリア後の案内
        case defaultPrompt
        /// クリップボードに画像がない場合の案内
        case clipboardEmpty
        /// OCR 解析実行中
        case analyzing
        /// 文字が検出されなかった場合
        case noTextDetected
        /// 解析成功時の検出メタデータサマリー
        case summary(DetectionMetadata)
        /// 画像デコード失敗（ファイル名）
        case imageLoadFailed(String)
        /// ファイル読み込み失敗（理由）
        case fileReadFailed(String)
        /// ドロップ画像データの読み込み失敗
        case droppedImageDataInvalid
        /// ドロップ抽出エラー
        case dropError(DropImageError)
        /// Vision OCR エラー
        case ocrError(VisionOCRError)
        /// 任意のカスタム文字列（テストや外部指定エラー用）
        case custom(String)
    }

    /// 現在選択中の出力フォーマット
    var selectedFormat: OutputFormat = .markdown
    /// 出力テキストエリアの現在の表示モード（初期状態はソース編集）
    var outputViewMode: OutputViewMode = .source
    /// プレビュー表示中の画像
    var previewImage: NSImage?
    /// 認識されたテキストブロック一覧（バウンディングボックス描画用）
    var recognizedBlocks: [RecognizedBlock] = []
    /// 最新の構造化解析結果
    var document: StructuredDocument?
    /// コードプレビュー領域で表示・編集中のテキスト
    var editableText: String = ""
    /// プレビュー側のリッチテキストエディタにおける現在の書式状態
    var richTextFormatState: RichTextFormatState = RichTextFormatState()
    /// OCR 解析を実行中かどうか
    var isAnalyzing: Bool = false
    /// 内部保持中のステータス状態
    private var statusState: StatusState = .defaultPrompt
    /// エラー表示フラグ（強調色表示用）
    var isErrorStatus: Bool = false

    /// 多言語表示および OCR 優先言語を管理する言語マネージャ
    let languageManager: AppLanguageManager

    /// リッチテキスト編集の未反映変更をフラッシュ同期するためのハンドラ
    @ObservationIgnored
    var richTextFlushHandler: (() async -> String?)?
    /// リッチテキスト編集から直近に同期したソース文字列（自己更新リロード抑止用）
    @ObservationIgnored
    private(set) var lastRichTextSyncedText: String?
    /// 現在のセッションで手編集・リッチ編集が行われたかどうか
    @ObservationIgnored
    private var hasManualEdits: Bool = false
    /// 現在のフォーマットへ遷移した直後の基準テキスト（現在フォーマット内での編集有無判定用）
    @ObservationIgnored
    private var lastFormatBaselineText: String?
    /// 編集済みセッションにおけるフォーマット別の保持テキストキャッシュ（戻り時の劣化防止用）
    @ObservationIgnored
    private var formatDrafts: [OutputFormat: String] = [:]

    /// クリップボード操作サービス
    @ObservationIgnored
    private let clipboardService: ClipboardService
    /// Vision OCR サービス
    @ObservationIgnored
    private let ocrService: VisionOCRService
    /// レイアウト解析エンジン
    @ObservationIgnored
    private let layoutAnalyzer: LayoutAnalyzer
    /// Markdown → HTML 変換に使用するプレビュービルダー
    @ObservationIgnored
    private let previewHTMLBuilder: PreviewHTMLBuilder = PreviewHTMLBuilder()
    /// リッチテキスト編集後の HTML を Markdown / クリーン HTML / プレーンテキストへ変換するコンバータ
    @ObservationIgnored
    private let richTextHTMLConverter: RichTextHTMLConverter = RichTextHTMLConverter()
    /// 直近に自動または明示解析したクリップボードの changeCount
    @ObservationIgnored
    private var lastAnalyzedChangeCount: Int?
    /// 実行中の非同期 OCR 解析タスク
    @ObservationIgnored
    private var activeAnalysisTask: Task<Void, Never>?
    /// 競合する非同期タスクの結果上書きを防ぐための世代番号
    @ObservationIgnored
    private var analysisGeneration: UInt64 = 0

    /// OCRDrawerViewModel を初期化する
    /// - Parameter clipboardService: クリップボードサービス
    /// - Parameter ocrService: Vision OCR サービス
    /// - Parameter layoutAnalyzer: レイアウト解析エンジン
    /// - Parameter languageManager: 表示言語および OCR 優先言語を管理するマネージャ
    /// - Returns: 初期化された OCRDrawerViewModel インスタンス
    init(
        clipboardService: ClipboardService = ClipboardService(),
        ocrService: VisionOCRService = VisionOCRService(),
        layoutAnalyzer: LayoutAnalyzer = LayoutAnalyzer(),
        languageManager: AppLanguageManager = AppLanguageManager()
    ) {
        self.clipboardService = clipboardService
        self.ocrService = ocrService
        self.layoutAnalyzer = layoutAnalyzer
        self.languageManager = languageManager
    }

    /// フッターに表示するローカライズ済みステータスメッセージ
    /// - Returns: 現在言語でフォーマットされたステータス文字列
    var statusMessage: String {
        get {
            formattedStatusMessage(for: statusState)
        }
        set {
            statusState = .custom(newValue)
        }
    }

    /// コピー可能なテキストが存在するかどうかを返す
    /// - Returns: 空白を除いたテキストが存在すれば true
    var canCopy: Bool {
        !editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 現在選択中の出力フォーマットがプレビュー表示に対応しているかどうかを返す
    /// - Returns: Markdown または HTML が選択されていれば true、Text の場合は false
    var supportsPreview: Bool {
        selectedFormat == .markdown || selectedFormat == .html
    }

    /// 現在テキストエリアをプレビュー表示すべきかどうかを返す
    /// - Returns: プレビュー対応フォーマットかつプレビューモード選択中であれば true
    var isShowingPreview: Bool {
        supportsPreview && outputViewMode == .preview
    }

    /// プレビュー側のリッチテキストエディタにフォーカスがあり編集中かどうかを返す
    /// - Returns: プレビュー表示中かつリッチテキストエディタがフォーカス中であれば true
    var isRichTextEditorFocused: Bool {
        isShowingPreview && richTextFormatState.isFocused
    }

    /// リッチテキスト書式ツールバーを表示すべきかどうかを返す（プレビュー表示中かつ非空テキスト時のみ表示）
    /// - Returns: ツールバーを表示すべき場合は true
    var shouldShowRichTextToolbar: Bool {
        isShowingPreview && canCopy
    }

    /// クリア対象の画像・解析結果・テキストが存在するかどうかを返す
    /// - Returns: 画像、解析結果、編集テキスト、または解析中状態のいずかがあれば true
    var hasClearableContent: Bool {
        previewImage != nil || document != nil || !recognizedBlocks.isEmpty || !editableText.isEmpty || isAnalyzing
    }

    /// 現在読み込まれている画像と解析結果・編集テキストをすべてクリアする
    func clearCurrentImage() {
        activeAnalysisTask?.cancel()
        activeAnalysisTask = nil
        analysisGeneration &+= 1

        previewImage = nil
        recognizedBlocks = []
        document = nil
        editableText = ""
        lastRichTextSyncedText = nil
        richTextFormatState = RichTextFormatState()
        resetManualEditTracking(baselineText: "")
        isAnalyzing = false
        isErrorStatus = false
        statusState = .defaultPrompt
    }

    /// クリップボードに画像が存在するかどうかを判定する
    /// - Returns: クリップボードに画像があれば true
    func clipboardHasImage() -> Bool {
        clipboardService.hasImage()
    }

    /// パネル表示時に呼び出され、クリップボードに新しい画像がある場合のみ自動で解析を開始する
    func handlePanelPresented() {
        let currentCount = clipboardService.currentChangeCount()
        // 前回解析時と changeCount が同じなら二重解析しない
        guard currentCount != lastAnalyzedChangeCount else { return }

        if let payload = clipboardService.readImage() {
            lastAnalyzedChangeCount = payload.changeCount
            startAnalysis(imageData: payload.imageData, previewImage: payload.image)
        }
    }

    /// Cmd+V 等でクリップボードから画像を明示的に読み込んで再解析する
    func pasteFromClipboard() {
        if let payload = clipboardService.readImage() {
            lastAnalyzedChangeCount = payload.changeCount
            startAnalysis(imageData: payload.imageData, previewImage: payload.image)
        } else {
            // 画像がない場合はクラッシュせず既存結果を維持して通知のみ更新する
            statusState = .clipboardEmpty
            isErrorStatus = false
        }
    }

    /// ファイル URL から画像を読み込んで解析する（D&D または NSOpenPanel 用）
    /// - Parameter url: 読み込み対象の画像ファイル URL
    func loadImage(from url: URL) {
        let hasSecurityScope = url.startAccessingSecurityScopedResource()
        defer {
            if hasSecurityScope {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: url)
            guard let image = NSImage(data: data) else {
                reportErrorState(.imageLoadFailed(url.lastPathComponent))
                return
            }
            startAnalysis(imageData: data, previewImage: image)
        } catch {
            reportErrorState(.fileReadFailed(error.localizedDescription))
        }
    }

    /// バイナリデータから画像を読み込んで解析する（D&D 生データ用）
    /// - Parameter data: 画像バイナリデータ
    func loadImage(from data: Data) {
        guard let image = NSImage(data: data) else {
            reportErrorState(.droppedImageDataInvalid)
            return
        }
        startAnalysis(imageData: data, previewImage: image)
    }

    /// ファイルプロミス受信で一時保存された画像ファイルを読み込み、読み込み完了後に一時ファイルを削除する
    /// - Parameter url: 一時ディレクトリ配下の画像ファイル URL
    func loadTemporaryImage(from url: URL) {
        defer {
            cleanupTemporaryFile(at: url)
        }
        loadImage(from: url)
    }

    /// ドロップ抽出結果（DroppedImageSource）に応じて画像読み込み・解析またはエラー通知を実行する
    /// - Parameter source: ImageDropPayloadExtractor が抽出したドロップ画像ソース
    func applyDroppedImageSource(_ source: DroppedImageSource) {
        switch source {
        case .fileURL(let url):
            loadImage(from: url)
        case .temporaryFileURL(let url):
            loadTemporaryImage(from: url)
        case .data(let data):
            loadImage(from: data)
        case .unsupportedError(let dropError):
            reportExternalErrorState(.dropError(dropError))
        case .unsupported(let message):
            reportExternalError(message)
        }
    }

    /// 外部コンポーネント（ドロップタブ等）で検出された読み込み失敗を既存のエラー表示へ反映する
    /// - Parameter message: ユーザーへ通知するエラーメッセージ
    func reportExternalError(_ message: String) {
        reportExternalErrorState(.custom(message))
    }

    /// 外部コンポーネントで検出された構造化エラーを進行中解析をキャンセルした上で反映する
    /// - Parameter state: 反映するエラー用の StatusState
    private func reportExternalErrorState(_ state: StatusState) {
        activeAnalysisTask?.cancel()
        activeAnalysisTask = nil
        analysisGeneration &+= 1
        reportErrorState(state)
    }

    /// 一時ディレクトリへ受信した画像ファイルと空の専用サブディレクトリを削除する
    /// - Parameter url: 削除対象の一時ファイル URL
    private func cleanupTemporaryFile(at url: URL) {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: url)

        let parentDir = url.deletingLastPathComponent()
        let grandParentName = parentDir.deletingLastPathComponent().lastPathComponent
        if grandParentName == "OCRftDropPromises" {
            try? fileManager.removeItem(at: parentDir)
        }
    }

    /// 出力フォーマットを切り替える（編集中の内容がある場合は相互変換・保持して引き継ぎ、未編集時は OCR 生成結果をそのまま表示する）
    /// - Parameter format: 切り替え先の出力フォーマット
    func selectFormat(_ format: OutputFormat) {
        let previousFormat = selectedFormat
        guard format != previousFormat else { return }

        // 現在のフォーマット内で手編集・リッチ編集が行われたかを判定する
        let baseline = lastFormatBaselineText ?? document?.content(for: previousFormat) ?? ""
        let matchesOriginalDocument = (document?.content(for: previousFormat) == editableText)
        let editedInCurrentFormat = (editableText != baseline) && !( !hasManualEdits && matchesOriginalDocument )

        if editedInCurrentFormat {
            hasManualEdits = true
            // 現在のフォーマットでの最新編集を正本とし、他フォーマットの古いキャッシュは破棄する
            formatDrafts = [previousFormat: editableText]
        }

        let sourceContentForConversion = editableText

        selectedFormat = format
        lastRichTextSyncedText = nil
        richTextFormatState = RichTextFormatState()
        // Text 形式はプレビュー非対応のため、自動的にソース編集表示へ戻す（Markdown ⇔ HTML 切替時は維持）
        if !supportsPreview {
            outputViewMode = .source
        }

        let nextText: String
        if !hasManualEdits {
            if let document {
                nextText = document.content(for: format)
            } else {
                nextText = sourceContentForConversion
            }
        } else if let cachedDraft = formatDrafts[format] {
            // 直前のフォーマット側が未編集のまま戻った場合は、劣化させず元の編集内容をそのまま復元する
            nextText = cachedDraft
        } else {
            let converted = convertContent(sourceContentForConversion, from: previousFormat, to: format)
            formatDrafts[format] = converted
            nextText = converted
        }

        editableText = nextText
        lastFormatBaselineText = nextText
    }

    /// プレビュー表示中の未反映リッチ編集をフラッシュ同期したうえで出力フォーマットを切り替える
    /// - Parameter format: 切り替え先の出力フォーマット
    func selectFormatWithRichTextFlush(_ format: OutputFormat) async {
        guard format != selectedFormat else { return }
        if isShowingPreview {
            await flushRichTextChangesIfNeeded()
        }
        selectFormat(format)
    }

    /// 出力フォーマット間で編集済みテキストを相互変換する
    /// - Parameter content: 変換元のテキスト
    /// - Parameter sourceFormat: 変換元のフォーマット
    /// - Parameter targetFormat: 変換先のフォーマット
    /// - Returns: 変換後のテキスト
    private func convertContent(
        _ content: String,
        from sourceFormat: OutputFormat,
        to targetFormat: OutputFormat
    ) -> String {
        guard sourceFormat != targetFormat else { return content }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return content
        }

        switch (sourceFormat, targetFormat) {
        case (.markdown, .html):
            let renderedHTML = previewHTMLBuilder.convertMarkdownToHTML(content)
            return richTextHTMLConverter.cleanHTMLFragment(renderedHTML)

        case (.html, .markdown):
            return richTextHTMLConverter.convertHTMLToMarkdown(content)

        case (.markdown, .plainText):
            let renderedHTML = previewHTMLBuilder.convertMarkdownToHTML(content)
            return richTextHTMLConverter.extractPlainText(from: renderedHTML)

        case (.html, .plainText):
            return richTextHTMLConverter.extractPlainText(from: content)

        case (.plainText, .markdown):
            return content

        case (.plainText, .html):
            return convertPlainTextToHTML(content)

        default:
            return content
        }
    }

    /// プレーンテキストをエスケープ済みの安全な HTML 段落断片へ変換する
    /// - Parameter plainText: 変換元のプレーンテキスト
    /// - Returns: `<p>` と `<br>` で構成された HTML 断片
    private func convertPlainTextToHTML(_ plainText: String) -> String {
        let normalized = plainText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let paragraphs = normalized
            .components(separatedBy: "\n\n")
            .map { paragraph -> String in
                let escapedLines = paragraph
                    .components(separatedBy: "\n")
                    .map { LayoutAnalyzer.escapeHTML($0) }
                    .joined(separator: "<br>")
                return "<p>\(escapedLines)</p>"
            }
        return paragraphs.joined(separator: "\n")
    }

    /// 手編集追跡状態およびフォーマット別ドラフトキャッシュをリセットする
    /// - Parameter baselineText: リセット後の基準テキスト
    private func resetManualEditTracking(baselineText: String) {
        hasManualEdits = false
        formatDrafts = [:]
        lastFormatBaselineText = baselineText
    }

    /// 出力テキストエリアの表示モード（ソース / プレビュー）を切り替える
    /// - Parameter mode: 切り替え先の表示モード
    func selectOutputViewMode(_ mode: OutputViewMode) {
        // プレビュー非対応フォーマット時は常にソース編集表示を維持する
        guard supportsPreview else {
            outputViewMode = .source
            lastRichTextSyncedText = nil
            richTextFormatState = RichTextFormatState()
            return
        }
        if mode == .source {
            lastRichTextSyncedText = nil
            richTextFormatState = RichTextFormatState()
        }
        outputViewMode = mode
    }

    /// プレビュー側のリッチテキスト編集結果（HTML 断片）を選択中フォーマットへ変換し、`editableText` へ同期する
    /// - Parameter bodyHTML: リッチテキストエディタから受け取った HTML 断片文字列
    /// - Parameter format: 変換先の出力フォーマット（省略時は現在選択中のフォーマット）
    func applyRichTextHTML(_ bodyHTML: String, for format: OutputFormat? = nil) {
        let targetFormat = format ?? selectedFormat
        guard targetFormat == selectedFormat, supportsPreview else { return }
        let converted = richTextHTMLConverter.convertRichTextHTML(bodyHTML, to: targetFormat)
        lastRichTextSyncedText = converted
        if editableText != converted {
            editableText = converted
            hasManualEdits = true
            formatDrafts = [targetFormat: converted]
            lastFormatBaselineText = converted
        }
    }

    /// リッチテキストエディタのカーソル・選択位置における書式状態を更新する
    /// - Parameter state: 新しい書式状態
    func updateRichTextFormatState(_ state: RichTextFormatState) {
        if richTextFormatState != state {
            richTextFormatState = state
        }
    }

    /// プレビュー表示中に未反映のリッチテキスト変更がある場合、即時フラッシュして `editableText` へ同期する
    func flushRichTextChangesIfNeeded() async {
        guard isShowingPreview, let handler = richTextFlushHandler else { return }
        let currentFormat = selectedFormat
        if let latestHTML = await handler() {
            applyRichTextHTML(latestHTML, for: currentFormat)
        }
    }

    /// 現在の編集済みテキストをクリップボードへコピーする
    /// - Returns: コピーを実行できた場合は true、空テキストの場合は false
    @discardableResult
    func copyCurrentText() -> Bool {
        guard canCopy else { return false }
        clipboardService.writeText(editableText)
        return true
    }

    /// NSOpenPanel を開いてユーザーに画像ファイルを選択させ、解析を実行する
    /// - Parameter parentWindow: シート表示先または前面化する親ウィンドウ
    /// - Parameter onCompletion: ファイル選択パネルが閉じられた後に呼ばれる完了コールバック
    func openFilePanel(
        relativeTo parentWindow: NSWindow? = nil,
        onCompletion: (@MainActor () -> Void)? = nil
    ) {
        let panel = NSOpenPanel()
        panel.title = languageManager.localizedString("open_panel.title")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image, .png, .jpeg, .tiff, .webP, .heic, .bmp, .gif]

        let handleSelection: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            defer {
                onCompletion?()
            }
            guard response == .OK, let url = panel.url else { return }
            self?.loadImage(from: url)
        }

        if let parentWindow {
            panel.beginSheetModal(for: parentWindow, completionHandler: handleSelection)
        } else {
            let response = panel.runModal()
            handleSelection(response)
        }
    }

    /// 既存の解析タスクをキャンセルし、新しい画像の非同期 OCR・レイアウト解析を開始する
    /// - Parameter imageData: 解析対象の画像バイナリデータ
    /// - Parameter previewImage: UI プレビュー用の NSImage
    private func startAnalysis(imageData: Data, previewImage: NSImage) {
        activeAnalysisTask?.cancel()
        analysisGeneration &+= 1
        let currentGeneration = analysisGeneration

        self.previewImage = previewImage
        self.recognizedBlocks = []
        self.document = nil
        self.editableText = ""
        self.lastRichTextSyncedText = nil
        self.richTextFormatState = RichTextFormatState()
        self.resetManualEditTracking(baselineText: "")
        self.isAnalyzing = true
        self.isErrorStatus = false
        self.statusState = .analyzing

        let ocrService = self.ocrService
        let layoutAnalyzer = self.layoutAnalyzer
        // 現在の解決済み表示言語を先頭優先に配置した認識言語リストを取得する
        let recognitionLanguages = self.languageManager.ocrRecognitionLanguages

        activeAnalysisTask = Task { [weak self] in
            do {
                let blocks = try await ocrService.recognizeText(
                    from: imageData,
                    recognitionLanguages: recognitionLanguages
                )
                try Task.checkCancellation()
                let structured = layoutAnalyzer.analyze(blocks)
                try Task.checkCancellation()

                await MainActor.run {
                    guard let self, self.analysisGeneration == currentGeneration else { return }
                    self.applyAnalysisResult(structured)
                }
            } catch is CancellationError {
                // 新規画像投入によるキャンセル時は何もしない
            } catch let ocrError as VisionOCRError {
                await MainActor.run {
                    guard let self, self.analysisGeneration == currentGeneration else { return }
                    self.reportErrorState(.ocrError(ocrError))
                }
            } catch {
                await MainActor.run {
                    guard let self, self.analysisGeneration == currentGeneration else { return }
                    self.reportErrorState(.custom(error.localizedDescription))
                }
            }
        }
    }

    /// 完了した構造化結果を UI 状態へ反映する
    /// - Parameter structured: LayoutAnalyzer が生成した StructuredDocument
    private func applyAnalysisResult(_ structured: StructuredDocument) {
        self.isAnalyzing = false
        self.document = structured
        self.recognizedBlocks = structured.blocks

        if structured.blocks.isEmpty {
            self.editableText = ""
            self.resetManualEditTracking(baselineText: "")
            self.statusState = .noTextDetected
            self.isErrorStatus = false
            return
        }

        // 表が検出された場合は自動で Markdown を初期選択する
        if structured.structureType == .table {
            self.selectedFormat = .markdown
        }

        self.lastRichTextSyncedText = nil
        self.richTextFormatState = RichTextFormatState()
        let initialText = structured.content(for: selectedFormat)
        self.editableText = initialText
        self.resetManualEditTracking(baselineText: initialText)
        self.statusState = .summary(structured.metadata)
        self.isErrorStatus = false
    }

    /// エラーステータスを構造化状態で UI へ反映する
    /// - Parameter state: 表示するエラー状態
    private func reportErrorState(_ state: StatusState) {
        isAnalyzing = false
        statusState = state
        isErrorStatus = true
    }

    /// StatusState を現在言語のローカライズ文字列へ変換する
    /// - Parameter state: 変換対象のステータス状態
    /// - Returns: ローカライズ済みステータス文字列
    private func formattedStatusMessage(for state: StatusState) -> String {
        switch state {
        case .defaultPrompt:
            return languageManager.localizedString("status.default")
        case .clipboardEmpty:
            return languageManager.localizedString("status.clipboard_empty")
        case .analyzing:
            return languageManager.localizedString("status.analyzing")
        case .noTextDetected:
            return languageManager.localizedString("status.no_text_detected")
        case .summary(let metadata):
            return formattedMetadataSummary(metadata)
        case .imageLoadFailed(let fileName):
            return languageManager.localizedString("error.image_load_failed", fileName)
        case .fileReadFailed(let reason):
            return languageManager.localizedString("error.file_read_failed", reason)
        case .droppedImageDataInvalid:
            return languageManager.localizedString("error.dropped_image_data_invalid")
        case .dropError(let dropError):
            return dropError.localizedMessage(using: languageManager)
        case .ocrError(let ocrError):
            switch ocrError {
            case .invalidImage:
                return languageManager.localizedString("error.ocr_invalid_image")
            case .recognitionFailed(let reason):
                return languageManager.localizedString("error.ocr_recognition_failed", reason)
            }
        case .custom(let message):
            return message
        }
    }

    /// DetectionMetadata から現在言語のフッターサマリー文字列を生成する
    /// - Parameter metadata: 構造解析メタデータ
    /// - Returns: ローカライズ済みサマリー文字列
    private func formattedMetadataSummary(_ metadata: DetectionMetadata) -> String {
        if metadata.blockCount == 0 {
            return languageManager.localizedString("status.no_text_detected")
        }
        if metadata.tableCount > 0,
           let rows = metadata.primaryTableRowCount,
           let columns = metadata.primaryTableColumnCount {
            if metadata.tableCount == 1 {
                return languageManager.localizedString("status.summary.table_single", rows, columns)
            }
            return languageManager.localizedString("status.summary.table_multiple", metadata.tableCount, rows, columns)
        }
        return languageManager.localizedString("status.summary.text_blocks", metadata.blockCount)
    }
}
