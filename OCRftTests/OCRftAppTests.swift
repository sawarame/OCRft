import AppKit
import Carbon.HIToolbox
import OCRftCore
import XCTest
@testable import OCRft

/// 単体テスト用に OS 登録・失敗・トリガーをシミュレートするモックホットキーサービス
@MainActor
private final class MockGlobalHotKeyService: GlobalHotKeyManaging {
    /// ホットキー押下時のコールバック
    var onHotKeyPressed: (@MainActor () -> Void)?
    /// 現在登録されているショートカット
    private(set) var registeredShortcut: HotKeyShortcut?
    /// register 呼び出し履歴
    private(set) var registeredHistory: [HotKeyShortcut] = []
    /// unregister 呼び出し回数
    private(set) var unregisterCount: Int = 0
    /// 登録失敗をシミュレートするショートカット集合
    var failingShortcuts: Set<HotKeyShortcut> = []

    /// 指定ショートカットの登録をシミュレートする
    /// - Parameter shortcut: 登録対象のショートカット
    func register(_ shortcut: HotKeyShortcut) throws {
        if failingShortcuts.contains(shortcut) {
            throw GlobalHotKeyError.registrationFailed(OSStatus(-9878))
        }
        registeredShortcut = shortcut
        registeredHistory.append(shortcut)
    }

    /// 登録解除をシミュレートする
    func unregister() {
        registeredShortcut = nil
        unregisterCount += 1
    }

    /// ホットキー押下イベントを擬似発火する
    func simulateTrigger() {
        onHotKeyPressed?()
    }
}

/// macOS アプリ層の ClipboardService・OCRDrawerViewModel・グローバルホットキー・設定永続化の動作を検証するテストケース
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

    /// クリップボードに画像がない状態で handlePanelPresented を呼んでも既存表示・メッセージが上書きされないことを検証する
    func testHandlePanelPresentedDoesNotOverwriteExistingStateWhenNoImage() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setString("テキストのみ", forType: .string)

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        viewModel.editableText = "既存の解析結果"
        viewModel.statusMessage = "既存のステータス"

        viewModel.handlePanelPresented()

        XCTAssertEqual(viewModel.editableText, "既存の解析結果")
        XCTAssertEqual(viewModel.statusMessage, "既存のステータス")
        XCTAssertFalse(viewModel.isAnalyzing)
    }

    /// 既定ショートカット（⌥⇧O）の定義・Carbon フラグ変換・表示フォーマットを検証する
    func testDefaultShortcutModelAndFormatting() {
        let shortcut = HotKeyShortcut.defaultShortcut
        XCTAssertEqual(shortcut.keyCode, UInt32(kVK_ANSI_O))
        XCTAssertEqual(shortcut.modifiers, [.option, .shift])
        XCTAssertEqual(shortcut.modifiers.carbonFlags, UInt32(optionKey | shiftKey))
        XCTAssertEqual(shortcut.displayString, "⌥⇧O")

        // 修飾記号の表示順（⌃ → ⌥ → ⇧ → ⌘）と特殊キー表示を検証する
        let allModifiers = HotKeyShortcut(
            keyCode: UInt32(kVK_Space),
            modifiers: [.command, .shift, .option, .control]
        )
        XCTAssertEqual(allModifiers.displayString, "⌃⌥⇧⌘Space")

        let functionKey = HotKeyShortcut(
            keyCode: UInt32(kVK_F5),
            modifiers: [.command, .option]
        )
        XCTAssertEqual(functionKey.displayString, "⌥⌘F5")

        // NSEvent.ModifierFlags 変換時に無関係なフラグ（capsLock 等）が除去されることを検証する
        let converted = HotKeyModifiers(eventModifierFlags: [.command, .shift, .capsLock, .numericPad])
        XCTAssertEqual(converted, [.command, .shift])
    }

    /// ショートカットバリデーションが単一キー・Shift のみ・修飾キー単体を拒否し有効な組み合わせを受理することを検証する
    func testHotKeyShortcutValidation() {
        // 修飾キーなし単一キーは拒否
        XCTAssertEqual(
            HotKeyShortcut.validate(keyCode: UInt32(kVK_ANSI_O), modifiers: []),
            .failure(.missingPrimaryModifier)
        )

        // Shift のみとの組み合わせは拒否
        XCTAssertEqual(
            HotKeyShortcut.validate(keyCode: UInt32(kVK_ANSI_O), modifiers: [.shift]),
            .failure(.missingPrimaryModifier)
        )

        // 修飾キー単体押下は拒否
        XCTAssertEqual(
            HotKeyShortcut.validate(keyCode: UInt32(kVK_Command), modifiers: [.command]),
            .failure(.modifierOnlyKey)
        )

        // ⌘ / ⌥ / ⌃ のいずれかを含む組み合わせは受理
        XCTAssertEqual(
            HotKeyShortcut.validate(keyCode: UInt32(kVK_ANSI_K), modifiers: [.command]),
            .success(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: [.command]))
        )
        XCTAssertEqual(
            HotKeyShortcut.validate(keyCode: UInt32(kVK_ANSI_K), modifiers: [.option]),
            .success(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: [.option]))
        )
        XCTAssertEqual(
            HotKeyShortcut.validate(keyCode: UInt32(kVK_ANSI_K), modifiers: [.control, .shift]),
            .success(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: [.control, .shift]))
        )
    }

    /// HotKeySettingsStore の未保存時既定値・カスタム永続化・無効化状態・デフォルト復元・破損値フォールバックを検証する
    func testHotKeySettingsStorePersistence() throws {
        let suiteName = "com.sawarame.OCRftTests.hotKey.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = HotKeySettingsStore(userDefaults: defaults)

        // 初回未保存時は既定ショートカット（⌥⇧O）を返す
        XCTAssertEqual(store.loadShortcut(), .defaultShortcut)

        // カスタムショートカットを保存し、別インスタンスから再読み込みできること
        let custom = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: [.command, .shift])
        store.saveShortcut(custom)
        let reloadedStore = HotKeySettingsStore(userDefaults: defaults)
        XCTAssertEqual(reloadedStore.loadShortcut(), custom)

        // クリア（無効化）後は未保存状態と区別され nil が返ること
        reloadedStore.saveShortcut(nil)
        XCTAssertNil(HotKeySettingsStore(userDefaults: defaults).loadShortcut())

        // デフォルトに戻すと ⌥⇧O が保存・復元されること
        let restored = reloadedStore.resetToDefault()
        XCTAssertEqual(restored, .defaultShortcut)
        XCTAssertEqual(HotKeySettingsStore(userDefaults: defaults).loadShortcut(), .defaultShortcut)

        // 破損した修飾キー（必須修飾なし）が書き込まれていた場合は安全に既定値へフォールバックすること
        defaults.set(true, forKey: "\(HotKeySettingsStore.defaultKeyPrefix).isConfigured")
        defaults.set(false, forKey: "\(HotKeySettingsStore.defaultKeyPrefix).isDisabled")
        defaults.set(Int(kVK_ANSI_A), forKey: "\(HotKeySettingsStore.defaultKeyPrefix).keyCode")
        defaults.set(0, forKey: "\(HotKeySettingsStore.defaultKeyPrefix).modifiers")
        XCTAssertEqual(HotKeySettingsStore(userDefaults: defaults).loadShortcut(), .defaultShortcut)
    }

    /// HotKeyManager の起動登録・終了解除・録音中の一時停止/Esc キャンセル/Delete クリア/バリデーション拒否を検証する
    func testHotKeyManagerLifecycleAndRecordingFlow() throws {
        let suiteName = "com.sawarame.OCRftTests.manager.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = HotKeySettingsStore(userDefaults: defaults)
        let service = MockGlobalHotKeyService()
        let manager = HotKeyManager(store: store, hotKeyService: service)

        var triggerCount = 0
        manager.onHotKeyPressed = {
            triggerCount += 1
        }

        // 起動時に既定値 ⌥⇧O が登録され、押下でコールバックが発火すること
        manager.activateOnLaunch()
        XCTAssertEqual(service.registeredShortcut, .defaultShortcut)
        XCTAssertTrue(manager.isRegistered)
        service.simulateTrigger()
        XCTAssertEqual(triggerCount, 1)

        // 録音開始すると登録が一時停止され、誤発火しないこと
        manager.beginRecording()
        XCTAssertTrue(manager.isRecording)
        XCTAssertNil(service.registeredShortcut)
        XCTAssertFalse(manager.isRegistered)
        service.simulateTrigger()
        XCTAssertEqual(triggerCount, 1)

        // 録音中に単一キーや Shift のみは拒否され、案内メッセージ表示のうえ録音継続すること
        manager.handleRecordedKeyDown(keyCode: UInt32(kVK_ANSI_A), modifierFlags: [])
        XCTAssertTrue(manager.isRecording)
        XCTAssertTrue(manager.isErrorFeedback)
        XCTAssertNotNil(manager.feedbackMessage)

        manager.handleRecordedKeyDown(keyCode: UInt32(kVK_ANSI_A), modifierFlags: [.shift])
        XCTAssertTrue(manager.isRecording)
        XCTAssertTrue(manager.isErrorFeedback)

        // Esc で録音キャンセルすると直前の設定が再登録復帰すること
        manager.handleRecordedKeyDown(keyCode: UInt32(kVK_Escape), modifierFlags: [])
        XCTAssertFalse(manager.isRecording)
        XCTAssertEqual(service.registeredShortcut, .defaultShortcut)
        XCTAssertTrue(manager.isRegistered)
        XCTAssertNil(manager.feedbackMessage)

        // 有効なキー組み合わせ（⌘⇧P）を録音すると即時反映・永続化されること
        manager.beginRecording()
        manager.handleRecordedKeyDown(keyCode: UInt32(kVK_ANSI_P), modifierFlags: [.command, .shift])
        let expectedCustom = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_P), modifiers: [.command, .shift])
        XCTAssertFalse(manager.isRecording)
        XCTAssertEqual(manager.currentShortcut, expectedCustom)
        XCTAssertEqual(service.registeredShortcut, expectedCustom)
        XCTAssertEqual(store.loadShortcut(), expectedCustom)

        // 録音中に Delete 単独押下でショートカットが無効化されること
        manager.beginRecording()
        manager.handleRecordedKeyDown(keyCode: UInt32(kVK_Delete), modifierFlags: [])
        XCTAssertFalse(manager.isRecording)
        XCTAssertNil(manager.currentShortcut)
        XCTAssertEqual(manager.shortcutDisplayText, "未設定")
        XCTAssertNil(service.registeredShortcut)
        XCTAssertNil(store.loadShortcut())

        // 無効化状態で再起動相当（activateOnLaunch）しても登録されないこと
        manager.activateOnLaunch()
        XCTAssertNil(service.registeredShortcut)
        XCTAssertFalse(manager.isRegistered)

        // デフォルトに戻すと ⌥⇧O が復元・再登録されること
        XCTAssertTrue(manager.resetToDefault())
        XCTAssertEqual(manager.currentShortcut, .defaultShortcut)
        XCTAssertEqual(service.registeredShortcut, .defaultShortcut)

        // 終了時に解除されること
        manager.deactivateOnTerminate()
        XCTAssertNil(service.registeredShortcut)
        XCTAssertFalse(manager.isRegistered)
    }

    /// ホットキー登録失敗時にエラーを表示し直前の有効設定へロールバックされることを検証する
    func testHotKeyManagerRollsBackOnRegistrationFailure() throws {
        let suiteName = "com.sawarame.OCRftTests.rollback.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = HotKeySettingsStore(userDefaults: defaults)
        let service = MockGlobalHotKeyService()
        let conflictingShortcut = HotKeyShortcut(keyCode: UInt32(kVK_Space), modifiers: [.command])
        service.failingShortcuts.insert(conflictingShortcut)

        let manager = HotKeyManager(store: store, hotKeyService: service)
        manager.activateOnLaunch()
        XCTAssertEqual(service.registeredShortcut, .defaultShortcut)

        // 競合するショートカットを録音しても失敗し、直前の ⌥⇧O が維持・再登録されること
        manager.beginRecording()
        manager.handleRecordedKeyDown(keyCode: UInt32(kVK_Space), modifierFlags: [.command])

        XCTAssertFalse(manager.isRecording)
        XCTAssertEqual(manager.currentShortcut, .defaultShortcut)
        XCTAssertEqual(service.registeredShortcut, .defaultShortcut)
        XCTAssertTrue(manager.isRegistered)
        XCTAssertTrue(manager.isErrorFeedback)
        XCTAssertNotNil(manager.feedbackMessage)
        XCTAssertEqual(store.loadShortcut(), .defaultShortcut)
    }
}
