import AppKit
import Foundation
import Observation
import OCRftCore
import UniformTypeIdentifiers

/// DrawerView の状態管理および OCR 解析・フォーマット切替・クリップボード操作を統括する ViewModel
@MainActor
@Observable
final class OCRDrawerViewModel {
    /// 初期状態・クリア後に表示する既定ステータスメッセージ
    private static let defaultStatusMessage = "画像をドロップするか Cmd+V で貼り付け"

    /// 現在選択中の出力フォーマット
    var selectedFormat: OutputFormat = .markdown
    /// プレビュー表示中の画像
    var previewImage: NSImage?
    /// 認識されたテキストブロック一覧（バウンディングボックス描画用）
    var recognizedBlocks: [RecognizedBlock] = []
    /// 最新の構造化解析結果
    var document: StructuredDocument?
    /// コードプレビュー領域で表示・編集中のテキスト
    var editableText: String = ""
    /// OCR 解析を実行中かどうか
    var isAnalyzing: Bool = false
    /// フッターに表示するステータスメッセージ
    var statusMessage: String = defaultStatusMessage
    /// エラー表示フラグ（強調色表示用）
    var isErrorStatus: Bool = false

    /// クリップボード操作サービス
    private let clipboardService: ClipboardService
    /// Vision OCR サービス
    private let ocrService: VisionOCRService
    /// レイアウト解析エンジン
    private let layoutAnalyzer: LayoutAnalyzer
    /// 直近に自動または明示解析したクリップボードの changeCount
    private var lastAnalyzedChangeCount: Int?
    /// 実行中の非同期 OCR 解析タスク
    private var activeAnalysisTask: Task<Void, Never>?
    /// 競合する非同期タスクの結果上書きを防ぐための世代番号
    private var analysisGeneration: UInt64 = 0

    /// OCRDrawerViewModel を初期化する
    /// - Parameter clipboardService: クリップボードサービス
    /// - Parameter ocrService: Vision OCR サービス
    /// - Parameter layoutAnalyzer: レイアウト解析エンジン
    /// - Returns: 初期化された OCRDrawerViewModel インスタンス
    init(
        clipboardService: ClipboardService = ClipboardService(),
        ocrService: VisionOCRService = VisionOCRService(),
        layoutAnalyzer: LayoutAnalyzer = LayoutAnalyzer()
    ) {
        self.clipboardService = clipboardService
        self.ocrService = ocrService
        self.layoutAnalyzer = layoutAnalyzer
    }

    /// コピー可能なテキストが存在するかどうかを返す
    /// - Returns: 空白を除いたテキストが存在すれば true
    var canCopy: Bool {
        !editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        isAnalyzing = false
        isErrorStatus = false
        statusMessage = Self.defaultStatusMessage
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
            statusMessage = "クリップボードに画像がありません"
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
                reportError("画像を読み込めませんでした: \(url.lastPathComponent)")
                return
            }
            startAnalysis(imageData: data, previewImage: image)
        } catch {
            reportError("ファイルの読み込みに失敗しました: \(error.localizedDescription)")
        }
    }

    /// バイナリデータから画像を読み込んで解析する（D&D 生データ用）
    /// - Parameter data: 画像バイナリデータ
    func loadImage(from data: Data) {
        guard let image = NSImage(data: data) else {
            reportError("ドロップされた画像データを読み込めませんでした")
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
        case .unsupported(let message):
            reportExternalError(message)
        }
    }

    /// 外部コンポーネント（ドロップタブ等）で検出された読み込み失敗を既存のエラー表示へ反映する
    /// - Parameter message: ユーザーへ通知するエラーメッセージ
    func reportExternalError(_ message: String) {
        activeAnalysisTask?.cancel()
        activeAnalysisTask = nil
        analysisGeneration &+= 1
        reportError(message)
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

    /// 出力フォーマットを切り替え、選択フォーマットの生成結果を TextEditor に再表示する（手編集は破棄）
    /// - Parameter format: 切り替え先の出力フォーマット
    func selectFormat(_ format: OutputFormat) {
        selectedFormat = format
        if let document {
            editableText = document.content(for: format)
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
    func openFilePanel(relativeTo parentWindow: NSWindow? = nil) {
        let panel = NSOpenPanel()
        panel.title = "解析する画像を選択"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image, .png, .jpeg, .tiff, .webP, .heic, .bmp, .gif]

        let handleSelection: (NSApplication.ModalResponse) -> Void = { [weak self] response in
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
        self.isAnalyzing = true
        self.isErrorStatus = false
        self.statusMessage = "文字を解析中..."

        let ocrService = self.ocrService
        let layoutAnalyzer = self.layoutAnalyzer

        activeAnalysisTask = Task { [weak self] in
            do {
                let blocks = try await ocrService.recognizeText(from: imageData)
                try Task.checkCancellation()
                let structured = layoutAnalyzer.analyze(blocks)
                try Task.checkCancellation()

                await MainActor.run {
                    guard let self, self.analysisGeneration == currentGeneration else { return }
                    self.applyAnalysisResult(structured)
                }
            } catch is CancellationError {
                // 新規画像投入によるキャンセル時は何もしない
            } catch {
                await MainActor.run {
                    guard let self, self.analysisGeneration == currentGeneration else { return }
                    self.isAnalyzing = false
                    self.reportError(error.localizedDescription)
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
            self.statusMessage = "文字が検出されませんでした"
            self.isErrorStatus = false
            return
        }

        // 表が検出された場合は自動で Markdown を初期選択する
        if structured.structureType == .table {
            self.selectedFormat = .markdown
        }

        self.editableText = structured.content(for: selectedFormat)
        self.statusMessage = structured.metadata.statusSummary
        self.isErrorStatus = false
    }

    /// エラーステータスを UI へ反映する
    /// - Parameter message: 表示するエラーメッセージ
    private func reportError(_ message: String) {
        isAnalyzing = false
        statusMessage = message
        isErrorStatus = true
    }
}
