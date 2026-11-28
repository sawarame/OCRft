import AppKit
import OCRftCore
import XCTest
@testable import OCRft

/// macOS アプリ層の ClipboardService と OCRDrawerViewModel の動作を検証するテストケース
@MainActor
final class OCRftAppTests: XCTestCase {

    /// 専用ペーストボードでテキスト書き込み・読み取りおよび空画像判定が正しく動作することを検証する
    func testClipboardServiceReadWrite() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let service = ClipboardService(pasteboard: pasteboard)
        XCTAssertNil(service.readImage())

        let initialCount = service.currentChangeCount()
        service.writeText("| Col1 | Col2 |")

        XCTAssertNotEqual(service.currentChangeCount(), initialCount)
        XCTAssertEqual(pasteboard.string(forType: .string), "| Col1 | Col2 |")
        XCTAssertFalse(service.hasImage())
    }

    /// 出力フォーマット切り替え時に生成結果が再表示され手編集がリセットされることを検証する
    func testViewModelFormatSwitchResetsManualEdits() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        let doc = StructuredDocument(
            structureType: .table,
            markdown: "| A | B |\n| --- | --- |\n| 1 | 2 |",
            html: "<table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td>1</td><td>2</td></tr></tbody></table>",
            plainText: "A\tB\n1\t2",
            blocks: [],
            metadata: DetectionMetadata(
                blockCount: 4,
                lineCount: 2,
                tableCount: 1,
                primaryTableRowCount: 2,
                primaryTableColumnCount: 2
            )
        )
        viewModel.document = doc
        viewModel.editableText = "手編集したテキスト"

        viewModel.selectFormat(.html)
        XCTAssertEqual(viewModel.selectedFormat, .html)
        XCTAssertEqual(viewModel.editableText, doc.html)

        viewModel.selectFormat(.plainText)
        XCTAssertEqual(viewModel.selectedFormat, .plainText)
        XCTAssertEqual(viewModel.editableText, doc.plainText)
    }

    /// クリップボードに画像がない状態で pasteFromClipboard を呼んでもクラッシュせず案内メッセージが表示されることを検証する
    func testPasteFromEmptyClipboardShowsNotice() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        viewModel.pasteFromClipboard()

        XCTAssertEqual(viewModel.statusMessage, "クリップボードに画像がありません")
        XCTAssertFalse(viewModel.isErrorStatus)
        XCTAssertFalse(viewModel.canCopy)
    }

    /// clearCurrentImage により画像・認識ブロック・ドキュメント・編集テキストがすべて初期化されることを検証する
    func testClearCurrentImageResetsState() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        viewModel.previewImage = NSImage(size: NSSize(width: 100, height: 100))
        viewModel.recognizedBlocks = [
            RecognizedBlock(text: "テスト", boundingBox: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.05))
        ]
        viewModel.document = .empty
        viewModel.editableText = "テスト"
        viewModel.isErrorStatus = true
        viewModel.statusMessage = "エラー"

        XCTAssertTrue(viewModel.hasClearableContent)

        viewModel.clearCurrentImage()

        XCTAssertNil(viewModel.previewImage)
        XCTAssertTrue(viewModel.recognizedBlocks.isEmpty)
        XCTAssertNil(viewModel.document)
        XCTAssertEqual(viewModel.editableText, "")
        XCTAssertFalse(viewModel.isAnalyzing)
        XCTAssertFalse(viewModel.isErrorStatus)
        XCTAssertFalse(viewModel.hasClearableContent)
        XCTAssertEqual(viewModel.statusMessage, "画像をドロップするか Cmd+V で貼り付け")
    }
}
