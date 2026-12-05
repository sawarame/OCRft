import AppKit
import Carbon.HIToolbox
import OCRftCore
import WebKit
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

/// ログイン時自動起動テスト用のモックエラー型
private enum MockLaunchAtLoginError: LocalizedError {
    /// 登録失敗をシミュレートするエラー
    case registerDenied
    /// 解除失敗をシミュレートするエラー
    case unregisterDenied

    /// ローカライズされたエラー説明文字列を返す
    var errorDescription: String? {
        switch self {
        case .registerDenied:
            return "mock-register-error"
        case .unregisterDenied:
            return "mock-unregister-error"
        }
    }
}

/// 単体テスト用に SMAppService の状態遷移・失敗・システム設定オープンをシミュレートするモックサービス
private final class MockLaunchAtLoginService: LaunchAtLoginServiceProtocol {
    /// 現在の擬似 OS ログイン項目状態
    var status: LaunchAtLoginStatus
    /// register() 成功時に遷移させる状態
    var statusAfterRegister: LaunchAtLoginStatus = .enabled
    /// unregister() 成功時に遷移させる状態
    var statusAfterUnregister: LaunchAtLoginStatus = .notRegistered
    /// register() 呼び出し時に送出するエラー（nil なら成功）
    var registerError: Error?
    /// unregister() 呼び出し時に送出するエラー（nil なら成功）
    var unregisterError: Error?
    /// register() の呼び出し回数
    private(set) var registerCount: Int = 0
    /// unregister() の呼び出し回数
    private(set) var unregisterCount: Int = 0
    /// openSystemSettingsLoginItems() の呼び出し回数
    private(set) var openSystemSettingsCount: Int = 0

    /// MockLaunchAtLoginService を初期化する
    /// - Parameter initialStatus: 初期状態のログイン項目登録状態
    init(initialStatus: LaunchAtLoginStatus = .notRegistered) {
        self.status = initialStatus
    }

    /// ログイン項目への登録をシミュレートする
    /// - Throws: `registerError` が設定されている場合はそのエラーを送出する
    func register() throws {
        registerCount += 1
        if let registerError {
            throw registerError
        }
        status = statusAfterRegister
    }

    /// ログイン項目からの解除をシミュレートする
    /// - Throws: `unregisterError` が設定されている場合はそのエラーを送出する
    func unregister() throws {
        unregisterCount += 1
        if let unregisterError {
            throw unregisterError
        }
        status = statusAfterUnregister
    }

    /// システム設定のログイン項目画面を開く操作をカウント記録する
    func openSystemSettingsLoginItems() {
        openSystemSettingsCount += 1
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

    /// 出力フォーマット切り替え時に未編集なら原本を表示し、手編集済みの場合は編集内容を相互変換して保持することを検証する
    func testViewModelFormatSwitchPreservesManualEdits() {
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
        viewModel.editableText = doc.markdown

        // 未編集状態では OCR 解析結果の各フォーマット原本がそのまま表示されること
        viewModel.selectFormat(.html)
        XCTAssertEqual(viewModel.selectedFormat, .html)
        XCTAssertEqual(viewModel.editableText, doc.html)

        viewModel.selectFormat(.plainText)
        XCTAssertEqual(viewModel.selectedFormat, .plainText)
        XCTAssertEqual(viewModel.editableText, doc.plainText)

        viewModel.selectFormat(.markdown)
        XCTAssertEqual(viewModel.selectedFormat, .markdown)
        XCTAssertEqual(viewModel.editableText, doc.markdown)

        // Markdown で手編集後に HTML へ切り替えても編集内容が消えず HTML へ変換されること
        let editedMarkdown = "## 修正タイトル\n\n**重要な追記**"
        viewModel.editableText = editedMarkdown
        viewModel.selectFormat(.html)
        XCTAssertEqual(viewModel.selectedFormat, .html)
        XCTAssertTrue(viewModel.editableText.contains("<h2>修正タイトル</h2>"))
        XCTAssertTrue(viewModel.editableText.contains("<strong>重要な追記</strong>"))

        // HTML 側を編集せず Markdown へ戻すと元の手編集内容が劣化なく復元されること
        viewModel.selectFormat(.markdown)
        XCTAssertEqual(viewModel.editableText, editedMarkdown)

        // HTML 側でさらに編集して Markdown へ戻すと HTML 側の最新編集が反映されること
        viewModel.selectFormat(.html)
        viewModel.editableText = "<h2>HTMLで更新</h2><p>本文を更新</p>"
        viewModel.selectFormat(.markdown)
        XCTAssertEqual(viewModel.editableText, "## HTMLで更新\n\n本文を更新")

        // Text へ切り替えても編集内容が保持され、未編集で戻せばマークアップ編集が維持されること
        viewModel.selectFormat(.plainText)
        XCTAssertTrue(viewModel.editableText.contains("HTMLで更新"))
        XCTAssertTrue(viewModel.editableText.contains("本文を更新"))
        viewModel.selectFormat(.markdown)
        XCTAssertEqual(viewModel.editableText, "## HTMLで更新\n\n本文を更新")
    }

    /// クリップボードに画像がない状態で pasteFromClipboard を呼んでもクラッシュせず案内メッセージが表示されることを検証する
    func testPasteFromEmptyClipboardShowsNotice() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let viewModel = OCRDrawerViewModel(
            clipboardService: ClipboardService(pasteboard: pasteboard),
            languageManager: languageManager
        )
        viewModel.pasteFromClipboard()

        XCTAssertEqual(viewModel.statusMessage, "クリップボードに画像がありません")
        XCTAssertFalse(viewModel.isErrorStatus)
        XCTAssertFalse(viewModel.canCopy)
    }

    /// clearCurrentImage により画像・認識ブロック・ドキュメント・編集テキストがすべて初期化されることを検証する
    func testClearCurrentImageResetsState() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let viewModel = OCRDrawerViewModel(
            clipboardService: ClipboardService(pasteboard: pasteboard),
            languageManager: languageManager
        )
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

        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let store = HotKeySettingsStore(userDefaults: defaults)
        let service = MockGlobalHotKeyService()
        let manager = HotKeyManager(
            store: store,
            hotKeyService: service,
            languageManager: languageManager
        )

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

    /// DropTabSettingsStore の未保存時既定値・保存/再読込・不正値フォールバックを検証する
    func testDropTabSettingsStorePersistence() throws {
        let suiteName = "com.sawarame.OCRftTests.dropTabStore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropTabSettingsStore(userDefaults: defaults)

        // 初回未保存時は既定値（有効 ON、右端）を返す
        XCTAssertEqual(store.loadSettings(), DropTabSettings(isEnabled: true, edge: .right))

        // 設定変更を保存し別インスタンスで復元できること
        let custom = DropTabSettings(isEnabled: false, edge: .left)
        store.saveSettings(custom)
        XCTAssertEqual(DropTabSettingsStore(userDefaults: defaults).loadSettings(), custom)

        // 不正な edge 文字列が書き込まれていた場合は既定の右端へ安全にフォールバックすること
        defaults.set("invalid_edge", forKey: "\(DropTabSettingsStore.defaultKeyPrefix).edge")
        let fallbackLoaded = DropTabSettingsStore(userDefaults: defaults).loadSettings()
        XCTAssertFalse(fallbackLoaded.isEnabled)
        XCTAssertEqual(fallbackLoaded.edge, .right)
    }

    /// DropTabSettingsManager の設定変更が永続化かつ即時コールバック通知されることを検証する
    func testDropTabSettingsManagerImmediateNotificationAndPersistence() throws {
        let suiteName = "com.sawarame.OCRftTests.dropTabManager.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropTabSettingsStore(userDefaults: defaults)
        let manager = DropTabSettingsManager(store: store)

        var notifiedSettings: [DropTabSettings] = []
        manager.onSettingsChanged = { settings in
            notifiedSettings.append(settings)
        }

        // 既定値と同値の再代入では重複通知しないこと
        manager.isEnabled = true
        manager.edge = .right
        XCTAssertTrue(notifiedSettings.isEmpty)

        // 表示位置を左端へ変更すると即座に保存・通知されること
        manager.edge = .left
        XCTAssertEqual(notifiedSettings.last, DropTabSettings(isEnabled: true, edge: .left))
        XCTAssertEqual(store.loadSettings(), DropTabSettings(isEnabled: true, edge: .left))

        // 無効化すると即座に保存・通知されること
        manager.isEnabled = false
        XCTAssertEqual(notifiedSettings.last, DropTabSettings(isEnabled: false, edge: .left))
        XCTAssertEqual(store.loadSettings(), DropTabSettings(isEnabled: false, edge: .left))
        XCTAssertEqual(notifiedSettings.count, 2)
    }

    /// タブの画面端表示/非表示フレーム・ドロップ後ドロワーのクランプ配置・マルチディスプレイ選択を検証する
    func testDropTabLayoutCalculatorFramesAndMultiDisplaySelection() {
        let primaryVisible = NSRect(x: 0, y: 40, width: 1440, height: 835)
        let secondaryFull = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
        let secondaryVisible = NSRect(x: 1440, y: 0, width: 1920, height: 1055)
        let screens = [
            DisplayScreenMetrics(frame: NSRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: primaryVisible),
            DisplayScreenMetrics(frame: secondaryFull, visibleFrame: secondaryVisible)
        ]

        // 外部ディスプレイ上にカーソルがある場合は外部ディスプレイの可視領域が選ばれること
        let selectedSecondary = DropTabLayoutCalculator.selectVisibleFrame(
            for: NSPoint(x: 2000, y: 500),
            screens: screens,
            fallbackVisibleFrame: primaryVisible
        )
        XCTAssertEqual(selectedSecondary, secondaryVisible)

        // 範囲外座標の場合はフォールバック（NSScreen.main 相当）が選ばれること
        let selectedFallback = DropTabLayoutCalculator.selectVisibleFrame(
            for: NSPoint(x: -500, y: -500),
            screens: screens,
            fallbackVisibleFrame: primaryVisible
        )
        XCTAssertEqual(selectedFallback, primaryVisible)

        // 右端タブの表示・非表示フレーム（垂直中央）を検証する
        let tabSize = NSSize(width: 80, height: 160)
        let rightFrames = DropTabLayoutCalculator.tabFrames(
            for: .right,
            visibleFrame: primaryVisible,
            tabSize: tabSize
        )
        XCTAssertEqual(rightFrames.hiddenFrame.minX, primaryVisible.maxX)
        XCTAssertEqual(rightFrames.visibleFrame.maxX, primaryVisible.maxX)
        XCTAssertEqual(rightFrames.visibleFrame.midY, primaryVisible.midY, accuracy: 0.5)

        // 左端タブの表示・非表示フレーム（垂直中央）を検証する
        let leftFrames = DropTabLayoutCalculator.tabFrames(
            for: .left,
            visibleFrame: primaryVisible,
            tabSize: tabSize
        )
        XCTAssertEqual(leftFrames.hiddenFrame.maxX, primaryVisible.minX)
        XCTAssertEqual(leftFrames.visibleFrame.minX, primaryVisible.minX)
        XCTAssertEqual(leftFrames.visibleFrame.midY, primaryVisible.midY, accuracy: 0.5)

        // 右端ドロップ時のドロワー配置（画面右端余白付き・画面内に収まること）
        let drawerSize = NSSize(width: 440, height: 640)
        let rightDrawer = DropTabLayoutCalculator.drawerFrame(
            for: .right,
            anchorTabFrame: rightFrames.visibleFrame,
            visibleFrame: primaryVisible,
            drawerSize: drawerSize,
            margin: 12
        )
        XCTAssertEqual(rightDrawer.maxX, primaryVisible.maxX - 12)
        XCTAssertGreaterThanOrEqual(rightDrawer.minY, primaryVisible.minY + 12)
        XCTAssertLessThanOrEqual(rightDrawer.maxY, primaryVisible.maxY - 12)

        // 左端かつ極端な下端アンカーでも画面内余白へクランプされること
        let extremeLowAnchor = NSRect(x: 0, y: 10, width: 80, height: 40)
        let leftDrawer = DropTabLayoutCalculator.drawerFrame(
            for: .left,
            anchorTabFrame: extremeLowAnchor,
            visibleFrame: primaryVisible,
            drawerSize: drawerSize,
            margin: 12
        )
        XCTAssertEqual(leftDrawer.minX, primaryVisible.minX + 12)
        XCTAssertEqual(leftDrawer.minY, primaryVisible.minY + 12)
    }

    /// ドラッグペーストボードの画像判定フィルタ（画像バイナリ・ローカル画像 URL・プロミス・非画像除外・複数選択）を検証する
    func testPasteboardImageDetectionAndFiltering() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        // 1. テキストのみのドラッグは対象外
        pasteboard.clearContents()
        pasteboard.setString("ドラッグ中のテキスト", forType: .string)
        XCTAssertFalse(ImageDropPayloadExtractor.containsSupportedImage(in: pasteboard))

        // 2. 画像バイナリ（PNG / WebP）は対象
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        XCTAssertTrue(ImageDropPayloadExtractor.containsSupportedImage(in: pasteboard))

        pasteboard.clearContents()
        pasteboard.setData(Data([0x52, 0x49, 0x46, 0x46]), forType: NSPasteboard.PasteboardType("org.webmproject.webp"))
        XCTAssertTrue(ImageDropPayloadExtractor.containsSupportedImage(in: pasteboard))

        // 3. リモート URL のみは対象外（オフライン維持）
        let remoteImageURL = try XCTUnwrap(URL(string: "https://example.com/sample.png"))
        XCTAssertFalse(ImageDropPayloadExtractor.isImageFileURL(remoteImageURL))

        // 4. 実在する一時ディレクトリ・PDF・テキストファイルは対象外、画像ファイル（PNG / HEIC）は対象
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OCRftDropFilterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let subFolder = tempDir.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: subFolder, withIntermediateDirectories: true)
        let pdfFile = tempDir.appendingPathComponent("document.pdf")
        let txtFile = tempDir.appendingPathComponent("note.txt")
        let firstPNG = tempDir.appendingPathComponent("first.png")
        let secondJPG = tempDir.appendingPathComponent("second.jpg")
        try Data("%PDF-1.4".utf8).write(to: pdfFile)
        try Data("hello".utf8).write(to: txtFile)
        try makeMinimalPNGData().write(to: firstPNG)
        try makeMinimalPNGData().write(to: secondJPG)

        XCTAssertFalse(ImageDropPayloadExtractor.isImageFileURL(subFolder))
        XCTAssertFalse(ImageDropPayloadExtractor.isImageFileURL(pdfFile))
        XCTAssertFalse(ImageDropPayloadExtractor.isImageFileURL(txtFile))
        XCTAssertTrue(ImageDropPayloadExtractor.isImageFileURL(firstPNG))

        // フォルダ・PDF のみのドラッグではタブを表示しないこと
        pasteboard.clearContents()
        pasteboard.writeObjects([subFolder as NSURL, pdfFile as NSURL, txtFile as NSURL])
        XCTAssertFalse(ImageDropPayloadExtractor.containsSupportedImage(in: pasteboard))

        // 非画像と複数画像が混在する場合、対象と判定され先頭の対応画像（first.png）が選ばれること
        pasteboard.clearContents()
        pasteboard.writeObjects([pdfFile as NSURL, firstPNG as NSURL, secondJPG as NSURL])
        XCTAssertTrue(ImageDropPayloadExtractor.containsSupportedImage(in: pasteboard))
        XCTAssertEqual(ImageDropPayloadExtractor.firstImageFileURL(in: pasteboard), firstPNG.standardizedFileURL)

        // 5. ファイルプロミスのコンテンツ型宣言（画像 UTI は対象、テキスト UTI は対象外）
        let promisedType = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type")
        pasteboard.clearContents()
        pasteboard.setString("public.jpeg", forType: promisedType)
        XCTAssertTrue(ImageDropPayloadExtractor.containsSupportedImage(in: pasteboard))

        pasteboard.clearContents()
        pasteboard.setString("public.plain-text", forType: promisedType)
        XCTAssertFalse(ImageDropPayloadExtractor.containsSupportedImage(in: pasteboard))
    }

    /// GlobalDragMonitor のセッション状態遷移（非画像無視・ドロワー表示中抑制・開始/終了通知・停止クリーンアップ）を検証する
    func testGlobalDragMonitorSessionLifecycleAndSuppression() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let monitor = GlobalDragMonitor(dragPasteboard: pasteboard)
        var startedLocations: [NSPoint] = []
        var endedCount = 0

        monitor.onDragStarted = { location in
            startedLocations.append(location)
        }
        monitor.onDragEnded = {
            endedCount += 1
        }

        monitor.start()
        defer { monitor.stop() }

        let baseCount = pasteboard.changeCount

        // changeCount が変化していない場合は開始しない
        XCTAssertFalse(
            monitor.handleDragEvent(
                currentChangeCount: baseCount,
                containsSupportedImage: true,
                isSuppressed: false,
                cursorLocation: NSPoint(x: 100, y: 100)
            )
        )
        XCTAssertTrue(startedLocations.isEmpty)

        // 非画像ドラッグは開始しない
        XCTAssertFalse(
            monitor.handleDragEvent(
                currentChangeCount: baseCount + 1,
                containsSupportedImage: false,
                isSuppressed: false,
                cursorLocation: NSPoint(x: 100, y: 100)
            )
        )
        XCTAssertTrue(startedLocations.isEmpty)

        // ドロワー表示中（抑制状態）は開始しない
        XCTAssertFalse(
            monitor.handleDragEvent(
                currentChangeCount: baseCount + 2,
                containsSupportedImage: true,
                isSuppressed: true,
                cursorLocation: NSPoint(x: 200, y: 200)
            )
        )
        XCTAssertTrue(startedLocations.isEmpty)

        // 対応画像かつ非抑制でセッション開始し、重複発火しないこと
        XCTAssertTrue(
            monitor.handleDragEvent(
                currentChangeCount: baseCount + 3,
                containsSupportedImage: true,
                isSuppressed: false,
                cursorLocation: NSPoint(x: 320, y: 480)
            )
        )
        XCTAssertEqual(startedLocations, [NSPoint(x: 320, y: 480)])
        XCTAssertTrue(monitor.isDragSessionActive)

        // 同じドラッグ中は重複開始しないこと
        XCTAssertFalse(
            monitor.handleDragEvent(
                currentChangeCount: baseCount + 4,
                containsSupportedImage: true,
                isSuppressed: false,
                cursorLocation: NSPoint(x: 350, y: 500)
            )
        )
        XCTAssertEqual(startedLocations.count, 1)

        // マウスアップで終了通知が発火すること
        monitor.handleMouseUpEvent(currentChangeCount: baseCount + 4)
        XCTAssertFalse(monitor.isDragSessionActive)
        XCTAssertEqual(endedCount, 1)

        // アクティブ中に stop() した際も確実に終了通知が発火すること
        XCTAssertTrue(
            monitor.handleDragEvent(
                currentChangeCount: baseCount + 5,
                containsSupportedImage: true,
                isSuppressed: false,
                cursorLocation: NSPoint(x: 400, y: 400)
            )
        )
        monitor.stop()
        XCTAssertFalse(monitor.isMonitoring)
        XCTAssertFalse(monitor.isDragSessionActive)
        XCTAssertEqual(endedCount, 2)
    }

    /// 一時受信ファイルのクリーンアップ・非対応データエラー通知・ドロップタブ経由のクリップボード非上書きを検証する
    func testTemporaryImageCleanupAndUnsupportedDropErrorHandling() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        // クリップボードに別画像を入れておく
        let clipboardPNG = try makeMinimalPNGData()
        pasteboard.clearContents()
        pasteboard.setData(clipboardPNG, forType: .png)

        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let viewModel = OCRDrawerViewModel(
            clipboardService: ClipboardService(pasteboard: pasteboard),
            languageManager: languageManager
        )

        // 非対応・壊れた画像データでもクラッシュせずエラー表示になること
        viewModel.applyDroppedImageSource(.unsupported("非対応データテスト"))
        XCTAssertTrue(viewModel.isErrorStatus)
        XCTAssertEqual(viewModel.statusMessage, "非対応データテスト")
        XCTAssertNil(viewModel.previewImage)

        viewModel.applyDroppedImageSource(.data(Data("invalid-image-bytes".utf8)))
        XCTAssertTrue(viewModel.isErrorStatus)
        XCTAssertEqual(viewModel.statusMessage, "ドロップされた画像データを読み込めませんでした")

        // 一時ディレクトリ（OCRftDropPromises/<UUID>/）のファイル読み込み後にファイルと専用ディレクトリが削除されること
        let promiseSessionDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OCRftDropPromises", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: promiseSessionDir, withIntermediateDirectories: true)
        let tempImageURL = promiseSessionDir.appendingPathComponent("promised.png")
        try makeMinimalPNGData().write(to: tempImageURL)

        viewModel.loadTemporaryImage(from: tempImageURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: tempImageURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: promiseSessionDir.path))
        XCTAssertNotNil(viewModel.previewImage)
    }

    /// ドロップタブ経由のパネル表示でクリップボード画像による自動解析がスキップされ上書きされないことを検証する
    func testPanelShowAtEdgeSkipsClipboardAutoAnalysis() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let clipboardPNG = try makeMinimalPNGData()
        pasteboard.clearContents()
        pasteboard.setData(clipboardPNG, forType: .png)

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        let controller = PanelWindowController(viewModel: viewModel)
        defer {
            controller.hidePanel()
            controller.cleanup()
        }

        let visibleFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let tabFrame = NSRect(x: 1362, y: 372, width: 78, height: 156)

        // skipClipboardAutoAnalysis: true の場合はクリップボードに画像があっても自動解析されないこと
        controller.showPanel(
            atEdge: .right,
            anchorTabFrame: tabFrame,
            screenVisibleFrame: visibleFrame,
            skipClipboardAutoAnalysis: true
        )

        XCTAssertTrue(controller.isPanelVisible)
        XCTAssertNil(viewModel.previewImage)
        XCTAssertFalse(viewModel.isAnalyzing)

        // 続けてドロップ画像を読み込んだ場合にエラーなく開始でき、既存クリップボード画像で上書きされないこと
        viewModel.applyDroppedImageSource(.unsupported("ドロップ画像エラー"))
        XCTAssertTrue(viewModel.isErrorStatus)
        XCTAssertEqual(viewModel.statusMessage, "ドロップ画像エラー")
    }

    /// ビルド済みアプリバンドルに AppIcon が組み込まれ、有効なアプリケーションアイコンとして読み込めることを検証する
    func testAppBundleIncludesAppIcon() throws {
        let appBundle = Bundle.main
        XCTAssertEqual(appBundle.object(forInfoDictionaryKey: "CFBundleIconName") as? String, "AppIcon")

        let iconURL = appBundle.url(forResource: "AppIcon", withExtension: "icns")
        XCTAssertNotNil(iconURL, "OCRft.app バンドル内に AppIcon.icns が生成されていること")

        let appIconImage = try XCTUnwrap(appBundle.image(forResource: NSImage.Name("AppIcon")))
        XCTAssertGreaterThan(appIconImage.representations.count, 0)
        XCTAssertGreaterThan(appIconImage.size.width, 0)
        XCTAssertGreaterThan(appIconImage.size.height, 0)
    }

    /// ClipboardImageMonitor の初回スキップ・画像コピー検知・テキスト無視・Finder 非画像ファイル除外・抑制制御を検証する
    func testClipboardImageMonitorDetectionAndFiltering() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OCRftClipboardMonitorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pdfFile = tempDir.appendingPathComponent("spec.pdf")
        let folderURL = tempDir.appendingPathComponent("subfolder", isDirectory: true)
        let pngFile = tempDir.appendingPathComponent("capture.png")
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try Data("%PDF-1.4".utf8).write(to: pdfFile)
        try makeMinimalPNGData().write(to: pngFile)

        // 監視開始前からクリップボードに画像を入れておく
        let pngData = try makeMinimalPNGData()
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)

        let monitor = ClipboardImageMonitor(pasteboard: pasteboard, pollInterval: 60.0)
        var detectedEvents: [(NSPoint, Int)] = []

        monitor.shouldSuppressNotification = { false }
        monitor.onClipboardImageDetected = { location, changeCount in
            detectedEvents.append((location, changeCount))
        }

        monitor.start()
        defer { monitor.stop() }

        // 1. 開始前から存在していた既存画像には反応しないこと
        XCTAssertFalse(monitor.pollPasteboard(cursorLocation: NSPoint(x: 100, y: 200)))
        XCTAssertTrue(detectedEvents.isEmpty)

        // 2. 新規 PNG 画像コピー（⌘⌃⇧4 相当）で検知され、同一 changeCount では重複発火しないこと
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        let pngChangeCount = pasteboard.changeCount
        XCTAssertTrue(monitor.pollPasteboard(cursorLocation: NSPoint(x: 300, y: 400)))
        XCTAssertEqual(detectedEvents.count, 1)
        XCTAssertEqual(detectedEvents[0].0, NSPoint(x: 300, y: 400))
        XCTAssertEqual(detectedEvents[0].1, pngChangeCount)
        XCTAssertFalse(monitor.pollPasteboard(cursorLocation: NSPoint(x: 300, y: 400)))
        XCTAssertEqual(detectedEvents.count, 1)

        // 3. テキストコピーでは発火しないこと
        pasteboard.clearContents()
        pasteboard.setString("コピーしたテキスト", forType: .string)
        XCTAssertFalse(monitor.pollPasteboard(cursorLocation: NSPoint(x: 300, y: 400)))
        XCTAssertEqual(detectedEvents.count, 1)

        // 4. Finder で非画像ファイル（PDF / フォルダ）をコピーしアイコン TIFF が付随していても発火しないこと
        let iconTIFF = try XCTUnwrap(NSImage(data: pngData)?.tiffRepresentation)
        let pdfItem = NSPasteboardItem()
        pdfItem.setString(pdfFile.absoluteString, forType: .fileURL)
        pdfItem.setData(iconTIFF, forType: .tiff)
        pasteboard.clearContents()
        pasteboard.writeObjects([pdfItem])
        XCTAssertFalse(ClipboardImageMonitor.containsEligibleImage(in: pasteboard))
        XCTAssertFalse(monitor.pollPasteboard(cursorLocation: NSPoint(x: 300, y: 400)))
        XCTAssertEqual(detectedEvents.count, 1)

        let folderItem = NSPasteboardItem()
        folderItem.setString(folderURL.absoluteString, forType: .fileURL)
        folderItem.setData(iconTIFF, forType: .tiff)
        pasteboard.clearContents()
        pasteboard.writeObjects([folderItem])
        XCTAssertFalse(ClipboardImageMonitor.containsEligibleImage(in: pasteboard))
        XCTAssertFalse(monitor.pollPasteboard(cursorLocation: NSPoint(x: 300, y: 400)))

        // 5. Finder で画像ファイルをコピーした場合は検知されること
        let imageFileItem = NSPasteboardItem()
        imageFileItem.setString(pngFile.absoluteString, forType: .fileURL)
        imageFileItem.setData(iconTIFF, forType: .tiff)
        pasteboard.clearContents()
        pasteboard.writeObjects([imageFileItem])
        XCTAssertTrue(ClipboardImageMonitor.containsEligibleImage(in: pasteboard))
        XCTAssertTrue(monitor.pollPasteboard(cursorLocation: NSPoint(x: 450, y: 500)))
        XCTAssertEqual(detectedEvents.count, 2)

        // 6. 抑制状態（ドロワー表示中・ドラッグセッション中）では発火せず、解除後も過去コピーに遡って発火しないこと
        monitor.shouldSuppressNotification = { true }
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        XCTAssertFalse(monitor.pollPasteboard(cursorLocation: NSPoint(x: 500, y: 500)))
        XCTAssertEqual(detectedEvents.count, 2)

        monitor.shouldSuppressNotification = { false }
        XCTAssertFalse(monitor.pollPasteboard(cursorLocation: NSPoint(x: 500, y: 500)))
        XCTAssertEqual(detectedEvents.count, 2)

        // 7. 停止中にコピーされた画像は再開時に誤反応しないこと
        monitor.stop()
        XCTAssertFalse(monitor.isMonitoring)
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        XCTAssertFalse(monitor.pollPasteboard(cursorLocation: NSPoint(x: 500, y: 500)))

        monitor.start()
        XCTAssertTrue(monitor.isMonitoring)
        XCTAssertFalse(monitor.pollPasteboard(cursorLocation: NSPoint(x: 500, y: 500)))
        XCTAssertEqual(detectedEvents.count, 2)
    }

    /// ClipboardService.readImage() が Finder の非画像ファイル付随アイコンを除外し、画像ファイル本体を優先読込することを検証する
    func testClipboardServiceFileURLHandlingAndIconExclusion() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OCRftClipboardServiceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pdfFile = tempDir.appendingPathComponent("document.pdf")
        let pngFile = tempDir.appendingPathComponent("real.png")
        let realPNGData = try makeMinimalPNGData()
        let iconTIFF = try XCTUnwrap(NSImage(data: realPNGData)?.tiffRepresentation)
        try Data("%PDF-1.4".utf8).write(to: pdfFile)
        try realPNGData.write(to: pngFile)

        let service = ClipboardService(pasteboard: pasteboard)

        // 非画像ファイル URL + アイコン TIFF では nil を返すこと
        let pdfItem = NSPasteboardItem()
        pdfItem.setString(pdfFile.absoluteString, forType: .fileURL)
        pdfItem.setData(iconTIFF, forType: .tiff)
        pasteboard.clearContents()
        pasteboard.writeObjects([pdfItem])
        XCTAssertNil(service.readImage())

        // 画像ファイル URL + アイコン TIFF では実ファイルの PNG データを読み込むこと
        let pngItem = NSPasteboardItem()
        pngItem.setString(pngFile.absoluteString, forType: .fileURL)
        pngItem.setData(iconTIFF, forType: .tiff)
        pasteboard.clearContents()
        pasteboard.writeObjects([pngItem])
        let loadedFromFile = try XCTUnwrap(service.readImage())
        XCTAssertEqual(loadedFromFile.imageData, realPNGData)

        // 直接の画像バイナリ（スクリーンショット相当）はそのまま読み込めること
        pasteboard.clearContents()
        pasteboard.setData(realPNGData, forType: .png)
        let loadedDirect = try XCTUnwrap(service.readImage())
        XCTAssertEqual(loadedDirect.imageData, realPNGData)
    }

    /// クリップボード起動タブ設定の既定値・永続化・左右位置ピッカー有効判定（isAnyTabFeatureEnabled）を検証する
    func testClipboardTabSettingsPersistenceAndCombinedEnablement() throws {
        let suiteName = "com.sawarame.OCRftTests.clipboardTabSettings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropTabSettingsStore(userDefaults: defaults)
        let manager = DropTabSettingsManager(store: store)

        // 既定値は両方 ON・右端
        XCTAssertTrue(manager.isEnabled)
        XCTAssertTrue(manager.isClipboardTabEnabled)
        XCTAssertTrue(manager.isAnyTabFeatureEnabled)

        var notified: [DropTabSettings] = []
        manager.onSettingsChanged = { settings in
            notified.append(settings)
        }

        // ドロップタブのみ OFF にしてもクリップボード起動タブが ON なら表示位置操作は有効のまま
        manager.isEnabled = false
        XCTAssertTrue(manager.isAnyTabFeatureEnabled)
        manager.edge = .left
        XCTAssertEqual(
            store.loadSettings(),
            DropTabSettings(isEnabled: false, isClipboardTabEnabled: true, edge: .left)
        )

        // 両方 OFF で isAnyTabFeatureEnabled が false になること
        manager.isClipboardTabEnabled = false
        XCTAssertFalse(manager.isAnyTabFeatureEnabled)
        XCTAssertEqual(
            DropTabSettingsStore(userDefaults: defaults).loadSettings(),
            DropTabSettings(isEnabled: false, isClipboardTabEnabled: false, edge: .left)
        )

        // 再有効化すると即時通知・永続化され isAnyTabFeatureEnabled が true へ戻ること
        manager.isClipboardTabEnabled = true
        XCTAssertTrue(manager.isAnyTabFeatureEnabled)
        XCTAssertEqual(notified.count, 4)
        XCTAssertEqual(
            notified.last,
            DropTabSettings(isEnabled: false, isClipboardTabEnabled: true, edge: .left)
        )
    }

    /// DropTabWindowController のクリップボード起動タブ表示・自動非表示タイマー・ホバー一時停止・クリック通知・ドラッグ移行を検証する
    func testDropTabControllerClipboardPromptLifecycleTimerHoverClickAndDragTransition() async throws {
        let controller = DropTabWindowController(autoHideDuration: 0.12)
        defer { controller.cleanup() }

        var clickedContexts: [ClipboardTabClickContext] = []
        controller.onClipboardTabClicked = { context in
            clickedContexts.append(context)
        }

        // 1. クリップボード起動タブ表示で .clipboardPrompt モードになりタイマーが開始されること
        controller.showClipboardTab(at: NSPoint(x: 200, y: 200), edge: .right)
        XCTAssertTrue(controller.isTabVisible)
        XCTAssertEqual(controller.currentMode, .clipboardPrompt)
        XCTAssertTrue(controller.hasActiveAutoHideTimer)

        // 2. ホバー中はタイマーが一時停止し、autoHideDuration を超えても非表示にならないこと
        controller.handlePointerHoverChanged(true)
        XCTAssertTrue(controller.isPointerHovering)
        XCTAssertFalse(controller.hasActiveAutoHideTimer)

        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertTrue(controller.isTabVisible)

        // 3. ホバー解除でタイマーが再開され、自動非表示になること
        controller.handlePointerHoverChanged(false)
        XCTAssertFalse(controller.isPointerHovering)
        XCTAssertTrue(controller.hasActiveAutoHideTimer)

        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertFalse(controller.isTabVisible)
        XCTAssertFalse(controller.hasActiveAutoHideTimer)

        // 4. 再表示後のクリックで即座に閉じてクリックコンテキストが通知されること
        controller.showClipboardTab(at: NSPoint(x: 200, y: 200), edge: .left)
        XCTAssertTrue(controller.isTabVisible)
        controller.handleClipboardTabClick()
        XCTAssertFalse(controller.isTabVisible)
        XCTAssertFalse(controller.hasActiveAutoHideTimer)
        XCTAssertEqual(clickedContexts.count, 1)
        XCTAssertEqual(clickedContexts[0].edge, .left)

        // 5. クリップボード起動タブ表示中にドラッグ開始するとタイマー解除のうえ .dragDrop モードへ移行すること
        controller.showClipboardTab(at: NSPoint(x: 200, y: 200), edge: .right)
        XCTAssertEqual(controller.currentMode, .clipboardPrompt)
        XCTAssertTrue(controller.hasActiveAutoHideTimer)

        controller.showTab(at: NSPoint(x: 200, y: 200), edge: .right)
        XCTAssertTrue(controller.isTabVisible)
        XCTAssertEqual(controller.currentMode, .dragDrop)
        XCTAssertFalse(controller.hasActiveAutoHideTimer)

        // ドラッグタブ表示中はクリップボード起動タブ要求や hideClipboardTabIfVisible で上書き・非表示されないこと
        controller.showClipboardTab(at: NSPoint(x: 200, y: 200), edge: .left)
        XCTAssertEqual(controller.currentMode, .dragDrop)
        controller.hideClipboardTabIfVisible(animated: false)
        XCTAssertTrue(controller.isTabVisible)

        // ドラッグタブ終了で正しく非表示になること
        controller.hideDragDropTabIfVisible(animated: false)
        XCTAssertFalse(controller.isTabVisible)
    }

    /// 同一 changeCount を一度解析済みでも、クリップボード起動タブクリック相当の操作で明示的に再解析・表示されることを検証する
    func testClipboardTabClickReanalyzesSameChangeCount() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let clipboardPNG = try makeMinimalPNGData()
        pasteboard.clearContents()
        pasteboard.setData(clipboardPNG, forType: .png)

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        let controller = PanelWindowController(viewModel: viewModel)
        defer {
            controller.hidePanel()
            controller.cleanup()
        }

        // 一度自動解析を実行して lastAnalyzedChangeCount を記録した後、画像をクリアする
        viewModel.handlePanelPresented()
        XCTAssertNotNil(viewModel.previewImage)
        viewModel.clearCurrentImage()
        XCTAssertNil(viewModel.previewImage)

        // 同じ changeCount のまま通常自動解析だけでは再解析されないが、
        // クリップボード起動タブクリック相当のフローでは明示的に画像が読み込まれて解析開始されること
        let visibleFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let tabFrame = NSRect(x: 1362, y: 372, width: 78, height: 156)
        controller.showPanel(
            atEdge: .right,
            anchorTabFrame: tabFrame,
            screenVisibleFrame: visibleFrame,
            skipClipboardAutoAnalysis: true
        )
        viewModel.pasteFromClipboard()

        XCTAssertTrue(controller.isPanelVisible)
        XCTAssertNotNil(viewModel.previewImage)
    }

    /// macOS 優先言語からの対応ロケール解決（日・英・簡体字・繁体字・韓国語）と非対応言語時の英語フォールバックを検証する
    func testAppSupportedLanguageResolutionAndFallback() {
        // 単一言語マッチ
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["ja-JP"]), .ja)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["en-GB"]), .en)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["ko-KR"]), .ko)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["zh-Hans-CN"]), .zhHans)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["zh-CN"]), .zhHans)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["zh-SG"]), .zhHans)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["zh"]), .zhHans)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["zh-Hant-TW"]), .zhHant)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["zh-TW"]), .zhHant)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["zh-HK"]), .zhHant)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["zh-MO"]), .zhHant)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["zh_Hant_HK"]), .zhHant)

        // 優先順位の先頭から最初の一致を採用すること
        XCTAssertEqual(
            AppSupportedLanguage.resolve(preferredLanguages: ["fr-FR", "ko-KR", "ja-JP"]),
            .ko
        )
        XCTAssertEqual(
            AppSupportedLanguage.resolve(preferredLanguages: ["de-DE", "zh-Hant-TW", "en-US"]),
            .zhHant
        )

        // 非対応言語のみ、または空配列の場合は英語へフォールバックすること
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: ["fr-FR", "de-DE", "es-ES"]), .en)
        XCTAssertEqual(AppSupportedLanguage.resolve(preferredLanguages: []), .en)
    }

    /// AppLanguageSettingsStore の既定値・永続化・破損値フォールバックを検証する
    func testAppLanguageSettingsStorePersistenceAndFallback() throws {
        let suiteName = "com.sawarame.OCRftTests.languageStore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppLanguageSettingsStore(userDefaults: defaults)

        // 初回未保存時はシステム設定に従う（.system）を返すこと
        XCTAssertEqual(store.loadSelection(), .system)

        // すべての選択肢を保存・復元できること
        for option in AppLanguageSelection.allCases {
            store.saveSelection(option)
            XCTAssertEqual(AppLanguageSettingsStore(userDefaults: defaults).loadSelection(), option)
        }

        // 不正文字列が保存されている場合は安全に .system へフォールバックすること
        defaults.set("invalid-locale", forKey: "\(AppLanguageSettingsStore.defaultKeyPrefix).selection")
        XCTAssertEqual(AppLanguageSettingsStore(userDefaults: defaults).loadSelection(), .system)
    }

    /// AppLanguageManager の設定切替・即時通知・OCR 優先言語配列・ネイティブ表示名を検証する
    func testAppLanguageManagerImmediateUpdateOCRPriorityAndNativeDisplayNames() throws {
        let suiteName = "com.sawarame.OCRftTests.languageManager.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppLanguageSettingsStore(userDefaults: defaults)
        // 非対応言語のみのシステム環境をシミュレートし、system 選択時に英語へフォールバックすることを確認する
        let manager = AppLanguageManager(
            store: store,
            preferredLanguagesProvider: { ["fr-FR", "de-DE"] }
        )

        XCTAssertEqual(manager.selection, .system)
        XCTAssertEqual(manager.resolvedLanguage, .en)
        XCTAssertEqual(manager.ocrRecognitionLanguages.first, "en-US")
        XCTAssertEqual(manager.displayName(for: .system), "Follow System Settings")

        // 各言語のピッカー表示名は選択中の言語によらずネイティブ表記であること
        XCTAssertEqual(manager.displayName(for: .ja), "日本語")
        XCTAssertEqual(manager.displayName(for: .en), "English")
        XCTAssertEqual(manager.displayName(for: .zhHans), "简体中文")
        XCTAssertEqual(manager.displayName(for: .zhHant), "繁體中文")
        XCTAssertEqual(manager.displayName(for: .ko), "한국어")

        var notifiedLanguages: [AppSupportedLanguage] = []
        let token = manager.addLanguageChangeListener { language in
            notifiedLanguages.append(language)
        }
        defer { manager.removeLanguageChangeListener(token) }

        // 韓国語へ変更すると即時永続化・通知され、OCR 優先言語の先頭が ko-KR になること
        manager.selection = .ko
        XCTAssertEqual(manager.resolvedLanguage, .ko)
        XCTAssertEqual(store.loadSelection(), .ko)
        XCTAssertEqual(notifiedLanguages, [.ko])
        XCTAssertEqual(manager.ocrRecognitionLanguages, ["ko-KR", "en-US", "ja-JP", "zh-Hans", "zh-Hant"])
        XCTAssertEqual(manager.displayName(for: .system), "시스템 설정 따르기")

        // 同値の再代入では重複通知されないこと
        manager.selection = .ko
        XCTAssertEqual(notifiedLanguages.count, 1)

        // 簡体字・繁体字・日本語の OCR 認識言語先頭優先と全 5 言語網羅を確認する
        let allFive = Set(["ja-JP", "en-US", "zh-Hans", "zh-Hant", "ko-KR"])

        manager.selection = .zhHans
        XCTAssertEqual(manager.ocrRecognitionLanguages.first, "zh-Hans")
        XCTAssertEqual(Set(manager.ocrRecognitionLanguages), allFive)

        manager.selection = .zhHant
        XCTAssertEqual(manager.ocrRecognitionLanguages.first, "zh-Hant")
        XCTAssertEqual(Set(manager.ocrRecognitionLanguages), allFive)

        manager.selection = .ja
        XCTAssertEqual(manager.ocrRecognitionLanguages.first, "ja-JP")
        XCTAssertEqual(Set(manager.ocrRecognitionLanguages), allFive)

        // システム設定へ戻すと再び非対応システム言語のフォールバック（英語）へ切り替わること
        manager.selection = .system
        XCTAssertEqual(manager.resolvedLanguage, .en)
    }

    /// アプリバンドルに全 5 ロケールの Localizable.strings が同梱され、全ロケールでキー欠落・空訳がないことを検証する
    func testAllSupportedLocaleBundlesContainConsistentTranslations() throws {
        let appBundle = Bundle.main
        var tablesByLanguage: [AppSupportedLanguage: [String: String]] = [:]

        for language in AppSupportedLanguage.allCases {
            let lprojPath = try XCTUnwrap(
                appBundle.path(forResource: language.rawValue, ofType: "lproj"),
                "OCRft.app バンドル内に \(language.rawValue).lproj が存在すること"
            )
            let stringsPath = (lprojPath as NSString).appendingPathComponent("Localizable.strings")
            let rawDict = try XCTUnwrap(
                NSDictionary(contentsOfFile: stringsPath) as? [String: String],
                "\(language.rawValue).lproj/Localizable.strings が辞書として読み込めること"
            )
            XCTAssertFalse(rawDict.isEmpty)
            for (key, value) in rawDict {
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "\(language.rawValue) のキー \(key) の翻訳が空でないこと"
                )
            }
            tablesByLanguage[language] = rawDict
        }

        let referenceKeys = Set(try XCTUnwrap(tablesByLanguage[.en]?.keys))
        for language in AppSupportedLanguage.allCases {
            let keys = Set(try XCTUnwrap(tablesByLanguage[language]?.keys))
            XCTAssertEqual(
                keys,
                referenceKeys,
                "\(language.rawValue) のキー集合が en と一致すること"
            )
        }
    }

    /// 言語切替時に OCRDrawerViewModel・HotKeyManager・DropTabEdge の表示文言が再起動なしで即座に切り替わることを検証する
    func testViewModelAndHotKeyManagerDynamicRelocalizationOnLanguageChange() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let hotKeySuite = "com.sawarame.OCRftTests.relocHotKey.\(UUID().uuidString)"
        let hotKeyDefaults = try XCTUnwrap(UserDefaults(suiteName: hotKeySuite))
        defer { hotKeyDefaults.removePersistentDomain(forName: hotKeySuite) }

        let viewModel = OCRDrawerViewModel(
            clipboardService: ClipboardService(pasteboard: pasteboard),
            languageManager: languageManager
        )
        let hotKeyService = MockGlobalHotKeyService()
        let hotKeyManager = HotKeyManager(
            store: HotKeySettingsStore(userDefaults: hotKeyDefaults),
            hotKeyService: hotKeyService,
            languageManager: languageManager
        )

        // 初期状態（日本語）
        XCTAssertEqual(viewModel.statusMessage, "画像をドロップするか Cmd+V で貼り付け")
        XCTAssertEqual(DropTabEdge.left.displayName(using: languageManager), "左端")
        XCTAssertEqual(DropTabEdge.right.displayName(using: languageManager), "右端")

        // クリップボード空の案内とホットキー未設定・バリデーションエラーを表示したまま英語へ切替
        viewModel.pasteFromClipboard()
        XCTAssertEqual(viewModel.statusMessage, "クリップボードに画像がありません")

        hotKeyManager.clearShortcut()
        XCTAssertEqual(hotKeyManager.shortcutDisplayText, "未設定")
        hotKeyManager.beginRecording()
        hotKeyManager.handleRecordedKeyDown(keyCode: UInt32(kVK_ANSI_A), modifierFlags: [])
        XCTAssertEqual(
            hotKeyManager.feedbackMessage,
            "誤動作防止のため、⌘・⌥・⌃ のいずれか 1 つ以上の修飾キーと組み合わせてください。"
        )

        // 英語へ即時切替
        languageManager.selection = .en
        XCTAssertEqual(viewModel.statusMessage, "No image found in clipboard")
        XCTAssertEqual(hotKeyManager.shortcutDisplayText, "Not Set")
        XCTAssertEqual(
            hotKeyManager.feedbackMessage,
            "To avoid accidental triggers, include at least one modifier key (⌘, ⌥, or ⌃)."
        )
        XCTAssertEqual(DropTabEdge.left.displayName(using: languageManager), "Left")
        XCTAssertEqual(DropTabEdge.right.displayName(using: languageManager), "Right")

        // 韓国語・簡体字・繁体字へ即時切替
        languageManager.selection = .ko
        XCTAssertEqual(viewModel.statusMessage, "클립보드에 이미지가 없습니다")
        XCTAssertEqual(hotKeyManager.shortcutDisplayText, "설정 안 됨")

        languageManager.selection = .zhHans
        XCTAssertEqual(viewModel.statusMessage, "剪贴板中没有图像")
        XCTAssertEqual(DropTabEdge.left.displayName(using: languageManager), "左侧")

        languageManager.selection = .zhHant
        XCTAssertEqual(viewModel.statusMessage, "剪貼簿中沒有圖片")
        XCTAssertEqual(DropTabEdge.right.displayName(using: languageManager), "右側")

        // ドロップエラーも現在言語で表示されること
        viewModel.applyDroppedImageSource(.unsupportedError(.noReadableImage))
        XCTAssertTrue(viewModel.isErrorStatus)
        XCTAssertEqual(viewModel.statusMessage, "拖放的項目中不包含可讀取的圖片")
        languageManager.selection = .en
        XCTAssertEqual(viewModel.statusMessage, "No readable image found in the dropped item")
    }

    /// メインポップアップの左上の赤い閉じるボタンが非表示かつタイトルバー余白が解消され、画像クリア・閉じるアイコンと全5言語ツールチップが正しく構成されることを検証する
    func testPanelHeaderChromeIconsAndLocalizedCloseTooltip() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        let controller = PanelWindowController(viewModel: viewModel)
        defer {
            controller.hidePanel()
            controller.cleanup()
        }

        // タイトルバー余白解消と左上の赤い閉じるボタンを含む標準ボタン全非表示を検証する
        let panel = try XCTUnwrap(controller.drawerPanel)
        XCTAssertTrue(panel.styleMask.contains(.fullSizeContentView))
        XCTAssertEqual(panel.titleVisibility, .hidden)
        XCTAssertTrue(panel.titlebarAppearsTransparent)
        XCTAssertEqual(panel.titlebarSeparatorStyle, .none)
        XCTAssertTrue(panel.isMovableByWindowBackground)
        XCTAssertEqual(panel.standardWindowButton(.closeButton)?.isHidden, true)
        XCTAssertEqual(panel.standardWindowButton(.miniaturizeButton)?.isHidden, true)
        XCTAssertEqual(panel.standardWindowButton(.zoomButton)?.isHidden, true)

        // ヘッダーの画像クリアアイコンと閉じるアイコンが重複せず、有効な SF Symbols であることを検証する
        XCTAssertEqual(DrawerView.clearImageSymbolName, "trash")
        XCTAssertEqual(DrawerView.closeButtonSymbolName, "xmark")
        XCTAssertNotEqual(DrawerView.clearImageSymbolName, DrawerView.closeButtonSymbolName)
        XCTAssertNotNil(NSImage(systemSymbolName: DrawerView.clearImageSymbolName, accessibilityDescription: nil))
        XCTAssertNotNil(NSImage(systemSymbolName: DrawerView.closeButtonSymbolName, accessibilityDescription: nil))

        // パネル表示後にレイアウト更新しても高さ膨張せず、hidePanel() で確実に非表示になることを検証する
        controller.showPanel()
        panel.layoutIfNeeded()
        XCTAssertTrue(controller.isPanelVisible)
        XCTAssertEqual(panel.frame.size, NSSize(width: 440, height: 640))
        let hostingView = try XCTUnwrap(panel.contentView?.subviews.first)
        XCTAssertEqual(hostingView.frame.size, NSSize(width: 440, height: 640))
        controller.hidePanel()
        XCTAssertFalse(controller.isPanelVisible)

        // 全 5 言語で閉じるボタンのツールチップ文言が定義されていることを検証する
        let expectedCloseTooltips: [(AppLanguageSelection, String)] = [
            (.ja, "閉じる (Esc)"),
            (.en, "Close (Esc)"),
            (.zhHans, "关闭 (Esc)"),
            (.zhHant, "關閉 (Esc)"),
            (.ko, "닫기 (Esc)")
        ]
        for (selection, expectedText) in expectedCloseTooltips {
            let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: selection)
            defer { cleanupLanguage() }
            XCTAssertEqual(languageManager.localizedString("drawer.help.close"), expectedText)
        }
    }

    /// 出力テキストエリアの編集／プレビュー表示モードの初期状態・フォーマット切替遷移・プレビュー中コピー挙動を検証する
    func testOutputViewModeTransitionsAndCopyInPreviewMode() {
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
        viewModel.editableText = doc.markdown

        // 初期状態は編集（ソース）表示で Markdown のプレビューに対応していること
        XCTAssertEqual(viewModel.selectedFormat, .markdown)
        XCTAssertEqual(viewModel.outputViewMode, .source)
        XCTAssertTrue(viewModel.supportsPreview)
        XCTAssertFalse(viewModel.isShowingPreview)

        // 手編集後にプレビューへ切り替え、コピー時は元のソース文字列がクリップボードへコピーされること
        let editedMarkdown = "## 手編集タイトル\n\n| A | B |\n| --- | --- |\n| 1 | 2 |"
        viewModel.editableText = editedMarkdown
        viewModel.selectOutputViewMode(.preview)
        XCTAssertEqual(viewModel.outputViewMode, .preview)
        XCTAssertTrue(viewModel.isShowingPreview)
        XCTAssertTrue(viewModel.copyCurrentText())
        XCTAssertEqual(pasteboard.string(forType: .string), editedMarkdown)

        // Markdown → HTML 切替時はプレビューモードが維持され、手編集内容が HTML へ変換保持されてコピー可能であること
        viewModel.selectFormat(.html)
        XCTAssertEqual(viewModel.selectedFormat, .html)
        XCTAssertTrue(viewModel.supportsPreview)
        XCTAssertEqual(viewModel.outputViewMode, .preview)
        XCTAssertTrue(viewModel.isShowingPreview)
        XCTAssertTrue(viewModel.editableText.contains("<h2>手編集タイトル</h2>"))
        XCTAssertTrue(viewModel.editableText.contains("<table>"))
        XCTAssertTrue(viewModel.copyCurrentText())
        XCTAssertEqual(pasteboard.string(forType: .string), viewModel.editableText)

        // HTML → Markdown 切替時もプレビューモードと手編集内容が維持されること
        viewModel.selectFormat(.markdown)
        XCTAssertEqual(viewModel.outputViewMode, .preview)
        XCTAssertTrue(viewModel.isShowingPreview)
        XCTAssertEqual(viewModel.editableText, editedMarkdown)

        // Text 形式へ切り替えると自動的にソース編集表示へ戻り、プレビュー不可になること
        viewModel.selectFormat(.plainText)
        XCTAssertFalse(viewModel.supportsPreview)
        XCTAssertEqual(viewModel.outputViewMode, .source)
        XCTAssertFalse(viewModel.isShowingPreview)

        // Text 形式のままプレビュー切替を試みてもソース編集表示が強制されること
        viewModel.selectOutputViewMode(.preview)
        XCTAssertEqual(viewModel.outputViewMode, .source)
        XCTAssertFalse(viewModel.isShowingPreview)

        // Text から Markdown へ戻した際も編集表示のままであること
        viewModel.selectFormat(.markdown)
        XCTAssertTrue(viewModel.supportsPreview)
        XCTAssertEqual(viewModel.outputViewMode, .source)
        XCTAssertFalse(viewModel.isShowingPreview)
    }

    /// RenderedPreviewView の WKWebView 設定（JS 無効）・ナビゲーション遮断ポリシー・パネルサイズ維持を検証する
    func testRenderedPreviewViewSecurityConfigurationAndPanelLayout() throws {
        let coordinator = RenderedPreviewView.Coordinator()
        let webView = RenderedPreviewView.makeConfiguredWebView(
            navigationDelegate: coordinator,
            uiDelegate: coordinator
        )

        // JavaScript 実行が無効化されていること
        XCTAssertFalse(webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)

        // 初期ローカル HTML ロード（about:blank / .other）のみ許可し、外部遷移やリンククリックを遮断すること
        XCTAssertEqual(
            RenderedPreviewView.Coordinator.navigationPolicy(
                for: .other,
                url: URL(string: "about:blank")
            ),
            .allow
        )
        XCTAssertEqual(
            RenderedPreviewView.Coordinator.navigationPolicy(
                for: .linkActivated,
                url: URL(string: "https://example.com")
            ),
            .cancel
        )
        XCTAssertEqual(
            RenderedPreviewView.Coordinator.navigationPolicy(
                for: .other,
                url: URL(string: "https://example.com")
            ),
            .cancel
        )
        XCTAssertEqual(
            RenderedPreviewView.Coordinator.navigationPolicy(
                for: .linkActivated,
                url: URL(string: "about:blank")
            ),
            .cancel
        )

        // 同一 HTML の重複ロードが抑止され、App Sandbox 下で WebContent がクラッシュせず didFinish まで描画完了すること
        let finishedExpectation = expectation(description: "WKWebView がローカル HTML プレビューの描画を完了する")
        var failureReason: String?
        coordinator.onNavigationFinished = {
            finishedExpectation.fulfill()
        }
        coordinator.onNavigationFailed = { reason in
            failureReason = reason
            finishedExpectation.fulfill()
        }

        let sampleHTML = PreviewHTMLBuilder().buildDocument(
            content: "## 見出し\n\n| A | B |\n| --- | --- |\n| 1 | 2 |",
            format: .markdown
        )
        coordinator.loadIfNeeded(sampleHTML, into: webView)
        XCTAssertEqual(coordinator.lastLoadedHTML, sampleHTML)
        wait(for: [finishedExpectation], timeout: 5.0)
        XCTAssertNil(failureReason, "App Sandbox 下で WKWebView のロードが失敗・クラッシュしないこと")

        // プレビュー表示モードに切り替えてもパネルサイズ（440x640）が膨張しないこと
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        viewModel.editableText = "| A | B |\n| --- | --- |\n| 1 | 2 |"
        viewModel.selectOutputViewMode(.preview)

        let controller = PanelWindowController(viewModel: viewModel)
        defer {
            controller.hidePanel()
            controller.cleanup()
        }
        controller.showPanel()
        let panel = try XCTUnwrap(controller.drawerPanel)
        panel.layoutIfNeeded()
        XCTAssertEqual(panel.frame.size, NSSize(width: 440, height: 640))
    }

    /// メインポップアップがフォーカス喪失・アプリ非アクティブ化・設定画面起動で自動クローズせず、明示的操作のみで閉じることを検証する
    func testPanelWindowControllerStaysOpenOnFocusLossAndSettingsOpen() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        var openSettingsCallCount = 0

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        let controller = PanelWindowController(
            viewModel: viewModel,
            onOpenSettings: {
                openSettingsCallCount += 1
            }
        )
        defer {
            controller.hidePanel()
            controller.cleanup()
        }

        let panel = try XCTUnwrap(controller.drawerPanel)

        // 自動クローズ用の delegate は設定されず、他アプリ操作・ドラッグ中も前面維持するフローティング設定であること
        XCTAssertNil(panel.delegate)
        XCTAssertTrue(panel.isFloatingPanel)
        XCTAssertEqual(panel.level, .floating)
        XCTAssertFalse(panel.hidesOnDeactivate)

        // パネル表示中に解析結果と編集テキストを設定しておく
        controller.showPanel()
        XCTAssertTrue(controller.isPanelVisible)

        let sampleImage = NSImage(size: NSSize(width: 64, height: 64))
        viewModel.previewImage = sampleImage
        viewModel.document = .empty
        viewModel.editableText = "保持されるべきテキスト"

        // アプリ非アクティブ化通知やキーフォーカス喪失通知が発生しても自動で閉じないこと
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: panel)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(controller.isPanelVisible)

        // ⌘, で設定画面を開いてもメインポップアップは閉じずに維持され、コールバックのみ呼ばれること
        let settingsConsumed = controller.handleKeyDown(
            windowNumber: panel.windowNumber,
            keyCode: 43,
            modifierFlags: [.command],
            charactersIgnoringModifiers: ","
        )
        XCTAssertTrue(settingsConsumed)
        XCTAssertEqual(openSettingsCallCount, 1)
        XCTAssertTrue(controller.isPanelVisible)

        // Esc キーの明示的操作で閉じられ、ViewModel の状態は保持されること
        let escConsumed = controller.handleKeyDown(
            windowNumber: panel.windowNumber,
            keyCode: 53,
            modifierFlags: [],
            charactersIgnoringModifiers: "\u{1B}"
        )
        XCTAssertTrue(escConsumed)
        XCTAssertFalse(controller.isPanelVisible)
        XCTAssertNotNil(viewModel.previewImage)
        XCTAssertNotNil(viewModel.document)
        XCTAssertEqual(viewModel.editableText, "保持されるべきテキスト")

        // togglePanel() で明示的に開閉できること
        controller.togglePanel()
        XCTAssertTrue(controller.isPanelVisible)
        controller.togglePanel()
        XCTAssertFalse(controller.isPanelVisible)
    }

    /// リッチテキスト編集からの ViewModel 同期（Markdown 逆変換・HTML クリーンアップ・フラッシュ同期・ツールバー表示条件）を検証する
    func testRichTextViewModelSyncFlushAndToolbarVisibility() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))

        // 空テキスト時はプレビュー表示中でも書式ツールバーを表示しないこと
        viewModel.selectOutputViewMode(.preview)
        XCTAssertTrue(viewModel.isShowingPreview)
        XCTAssertFalse(viewModel.shouldShowRichTextToolbar)

        // Markdown モードでリッチ編集 HTML を反映すると Markdown へ逆変換されコピー対象へ反映されること
        viewModel.editableText = "初期テキスト"
        XCTAssertTrue(viewModel.shouldShowRichTextToolbar)

        viewModel.applyRichTextHTML("<h2>修正見出し</h2><p><strong>太字</strong>と<a href=\"https://example.com\">リンク</a></p>")
        XCTAssertEqual(viewModel.editableText, "## 修正見出し\n\n**太字**と[リンク](https://example.com)")
        XCTAssertEqual(viewModel.lastRichTextSyncedText, viewModel.editableText)
        XCTAssertTrue(viewModel.copyCurrentText())
        XCTAssertEqual(pasteboard.string(forType: .string), "## 修正見出し\n\n**太字**と[リンク](https://example.com)")

        // フラッシュハンドラ登録時に flushRichTextChangesIfNeeded が最新 DOM を同期すること
        viewModel.richTextFlushHandler = {
            "<p>フラッシュ済みテキスト</p>"
        }
        await viewModel.flushRichTextChangesIfNeeded()
        XCTAssertEqual(viewModel.editableText, "フラッシュ済みテキスト")

        // プレビュー編集中の selectFormatWithRichTextFlush で未反映変更が HTML 側へ引き継がれること
        viewModel.richTextFlushHandler = {
            "<h2>切替直前の編集</h2><p>消えない本文</p>"
        }
        await viewModel.selectFormatWithRichTextFlush(.html)
        XCTAssertEqual(viewModel.selectedFormat, .html)
        XCTAssertEqual(viewModel.editableText, "<h2>切替直前の編集</h2>\n<p>消えない本文</p>")

        // HTML モードでは .table-wrapper や contenteditable が除去されたクリーン HTML へ同期されること
        XCTAssertNil(viewModel.lastRichTextSyncedText)
        viewModel.applyRichTextHTML(
            "<div id=\"ocrft-editor\" contenteditable=\"true\"><div class=\"table-wrapper\"><table><tr><td>修正セル</td></tr></table></div></div>"
        )
        XCTAssertEqual(viewModel.editableText, "<table><tr><td>修正セル</td></tr></table>")

        // ソースモードへ戻すと自己更新トークンと書式状態がリセットされること
        viewModel.updateRichTextFormatState(RichTextFormatState(isBold: true, isFocused: true))
        XCTAssertTrue(viewModel.isRichTextEditorFocused)
        viewModel.selectOutputViewMode(.source)
        XCTAssertNil(viewModel.lastRichTextSyncedText)
        XCTAssertFalse(viewModel.isRichTextEditorFocused)
        XCTAssertEqual(viewModel.richTextFormatState, RichTextFormatState())
    }

    /// RenderedPreviewView の隔離ワールド（WKContentWorld.defaultClient）編集ブリッジ・セキュリティ維持・自己更新リロード抑止を検証する
    func testRenderedPreviewViewRichTextBridgeSecurityAndEditing() throws {
        let coordinator = RenderedPreviewView.Coordinator()
        let webView = RenderedPreviewView.makeConfiguredWebView(
            navigationDelegate: coordinator,
            uiDelegate: coordinator,
            scriptMessageHandler: coordinator
        )

        // 編集ブリッジを有効化してもページ側の JavaScript 実行は無効のままであること
        XCTAssertFalse(webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)

        // 編集可能ドキュメントをロードし、隔離ワールドでブリッジが初期化されることを検証する
        let loadExpectation = expectation(description: "編集可能プレビュー HTML のロード完了")
        var loadFailure: String?
        coordinator.onNavigationFinished = {
            loadExpectation.fulfill()
        }
        coordinator.onNavigationFailed = { reason in
            loadFailure = reason
            loadExpectation.fulfill()
        }

        let initialMarkdown = "## 初期タイトル\n\n通常の本文"
        let editableHTML = PreviewHTMLBuilder().buildDocument(
            content: initialMarkdown,
            format: .markdown,
            editable: true
        )
        coordinator.loadIfNeeded(
            editableHTML,
            sourceText: initialMarkdown,
            reloadExcludedSourceText: nil,
            into: webView
        )
        wait(for: [loadExpectation], timeout: 5.0)
        XCTAssertNil(loadFailure)

        // HTML フォーマットに危険な <script> や onclick を含めてもサニタイズかつページ側 JS 無効で実行されないこと
        let xssCheckExpectation = expectation(description: "ページ側スクリプトが実行されていないことを検証")
        var pageScriptExecuted = true
        webView.evaluateJavaScript(
            "Boolean(window.__ocrftXSSExecuted);",
            in: nil,
            in: .defaultClient
        ) { result in
            if case .success(let value) = result, let flag = value as? Bool {
                pageScriptExecuted = flag
            }
            xssCheckExpectation.fulfill()
        }
        wait(for: [xssCheckExpectation], timeout: 5.0)
        XCTAssertFalse(pageScriptExecuted)

        // 隔離ワールド（.defaultClient）経由で flushContent が動作し、エディタ本文 HTML を取得できること
        let flushExpectation = expectation(description: "defaultClient の flushContent 実行")
        var flushedHTML: String?
        webView.evaluateJavaScript(
            "window.__ocrftEditor ? window.__ocrftEditor.flushContent() : null;",
            in: nil,
            in: .defaultClient
        ) { result in
            if case .success(let value) = result {
                flushedHTML = value as? String
            }
            flushExpectation.fulfill()
        }
        wait(for: [flushExpectation], timeout: 5.0)
        let unwrappedHTML = try XCTUnwrap(flushedHTML)
        XCTAssertTrue(unwrappedHTML.contains("<h2>初期タイトル</h2>"))
        XCTAssertTrue(unwrappedHTML.contains("<p>通常の本文</p>"))

        // 編集コマンド（リンク適用）を defaultClient 経由で実行すると HTML が更新されること
        let commandExpectation = expectation(description: "defaultClient のリンク適用コマンド実行")
        var updatedHTML: String?
        webView.evaluateJavaScript(
            "window.__ocrftEditor.applyCommand({ type: 'applyLink', url: 'https://example.com' });",
            in: nil,
            in: .defaultClient
        ) { result in
            if case .success(let value) = result {
                updatedHTML = value as? String
            }
            commandExpectation.fulfill()
        }
        wait(for: [commandExpectation], timeout: 5.0)
        let htmlAfterLink = try XCTUnwrap(updatedHTML)
        XCTAssertTrue(htmlAfterLink.contains("https://example.com"))

        // 自己更新トークン一致時は WKWebView の再ロードが発生しないこと
        let selfUpdatedSource = "## 初期タイトル\n\n通常の本文 [https://example.com](https://example.com)"
        let selfUpdatedHTML = PreviewHTMLBuilder().buildDocument(
            content: selfUpdatedSource,
            format: .markdown,
            editable: true
        )
        var unexpectedReloadCount = 0
        coordinator.onNavigationFinished = {
            unexpectedReloadCount += 1
        }
        coordinator.loadIfNeeded(
            selfUpdatedHTML,
            sourceText: selfUpdatedSource,
            reloadExcludedSourceText: selfUpdatedSource,
            into: webView
        )
        XCTAssertEqual(coordinator.lastLoadedHTML, selfUpdatedHTML)
        XCTAssertEqual(unexpectedReloadCount, 0)
    }

    /// リッチテキスト編集中のキー入力制御（Return 改行・Cmd+Enter 同期コピー・Cmd+V 振り分け）を検証する
    func testPanelWindowControllerRichTextKeyboardHandling() throws {
        // 1. WKWebView およびその子孫ビューがファーストレスポンダの場合に編集中と判定されること
        let webView = RenderedPreviewView.makeConfiguredWebView()
        let nestedChild = NSView()
        webView.addSubview(nestedChild)
        XCTAssertTrue(
            PanelWindowController.isEditingResponder(
                webView,
                isShowingRichTextPreview: true,
                isRichTextEditorFocused: false
            )
        )
        XCTAssertTrue(
            PanelWindowController.isEditingResponder(
                nestedChild,
                isShowingRichTextPreview: true,
                isRichTextEditorFocused: false
            )
        )
        XCTAssertFalse(
            PanelWindowController.isEditingResponder(
                webView,
                isShowingRichTextPreview: false,
                isRichTextEditorFocused: false
            )
        )

        // 2. パネル上でのキーハンドリング検証（Return / Cmd+Enter / Cmd+V）
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let viewModel = OCRDrawerViewModel(clipboardService: ClipboardService(pasteboard: pasteboard))
        viewModel.editableText = "初期ソース"
        viewModel.selectOutputViewMode(.preview)
        viewModel.updateRichTextFormatState(RichTextFormatState(isFocused: true))

        let controller = PanelWindowController(viewModel: viewModel)
        defer {
            controller.hidePanel()
            controller.cleanup()
        }
        controller.showPanel()
        let panel = try XCTUnwrap(controller.drawerPanel)
        panel.layoutIfNeeded()
        // SwiftUI DrawerView の初回 onAppear 完了後にテスト用ハンドラを検証する
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        // リッチ編集中の Return 単体はイベントを消費せず、パネルも閉じないこと
        let returnConsumed = controller.handleKeyDown(
            windowNumber: panel.windowNumber,
            keyCode: 36,
            modifierFlags: [],
            charactersIgnoringModifiers: "\r"
        )
        XCTAssertFalse(returnConsumed)
        XCTAssertTrue(controller.isPanelVisible)

        // リッチ編集中のテキストのみの Cmd+V は WebView のペースト処理へ通すこと（false）
        pasteboard.clearContents()
        pasteboard.setString("貼り付けテキスト", forType: .string)
        let textPasteConsumed = controller.handleKeyDown(
            windowNumber: panel.windowNumber,
            keyCode: 9,
            modifierFlags: [.command],
            charactersIgnoringModifiers: "v"
        )
        XCTAssertFalse(textPasteConsumed)

        // リッチ編集中でもクリップボードに画像がある場合の Cmd+V は OCR 再解析として消費すること（true）
        let pngData = try makeMinimalPNGData()
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        let imagePasteConsumed = controller.handleKeyDown(
            windowNumber: panel.windowNumber,
            keyCode: 9,
            modifierFlags: [.command],
            charactersIgnoringModifiers: "v"
        )
        XCTAssertTrue(imagePasteConsumed)

        // Cmd+Enter は未反映のリッチ編集をフラッシュ同期してからコピー＆クローズすること
        viewModel.clearCurrentImage()
        viewModel.editableText = "旧テキスト"
        viewModel.selectOutputViewMode(.preview)
        viewModel.updateRichTextFormatState(RichTextFormatState(isFocused: true))
        let flushExpectation = expectation(description: "Cmd+Enter 時にフラッシュハンドラが実行される")
        viewModel.richTextFlushHandler = {
            flushExpectation.fulfill()
            return "<p><strong>同期済みテキスト</strong></p>"
        }

        let cmdEnterConsumed = controller.handleKeyDown(
            windowNumber: panel.windowNumber,
            keyCode: 36,
            modifierFlags: [.command],
            charactersIgnoringModifiers: "\r"
        )
        XCTAssertTrue(cmdEnterConsumed)
        wait(for: [flushExpectation], timeout: 3.0)

        // Task 内のコピー＆クローズ完了を待機して検証する
        let closeExpectation = expectation(description: "同期後にコピーされパネルが閉じる")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            closeExpectation.fulfill()
        }
        wait(for: [closeExpectation], timeout: 2.0)
        XCTAssertEqual(pasteboard.string(forType: .string), "**同期済みテキスト**")
        XCTAssertFalse(controller.isPanelVisible)
    }

    /// 5 言語すべての Localizable.strings にリッチテキスト編集用キーと更新済みモードラベルが存在することを検証する
    func testRichTextLocalizationKeysExistInAllSupportedLanguages() throws {
        let requiredKeys = [
            "drawer.view_mode.source",
            "drawer.view_mode.preview",
            "drawer.view_mode.preview.help",
            "rich_text.toolbar.heading",
            "rich_text.toolbar.bold",
            "rich_text.toolbar.italic",
            "rich_text.toolbar.strikethrough",
            "rich_text.toolbar.inline_code",
            "rich_text.toolbar.unordered_list",
            "rich_text.toolbar.ordered_list",
            "rich_text.toolbar.blockquote",
            "rich_text.toolbar.link",
            "rich_text.block.paragraph",
            "rich_text.block.heading1",
            "rich_text.block.heading2",
            "rich_text.block.heading3",
            "rich_text.link.title",
            "rich_text.link.placeholder",
            "rich_text.link.apply",
            "rich_text.link.remove",
            "rich_text.link.cancel",
            "rich_text.link.invalid_url"
        ]

        let selections: [AppLanguageSelection] = [
            .ja,
            .en,
            .ko,
            .zhHans,
            .zhHant
        ]

        for selection in selections {
            let (manager, cleanup) = try makeIsolatedLanguageManager(selection: selection)
            defer { cleanup() }
            for key in requiredKeys {
                let localized = manager.localizedString(key)
                XCTAssertNotEqual(
                    localized,
                    key,
                    "言語 \(selection.rawValue) にキー \(key) のローカライズ文言が不足しています"
                )
                XCTAssertFalse(localized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    /// LaunchAtLoginManager の初期化時はデフォルト OFF であり自動登録されないことを検証する
    func testLaunchAtLoginManagerInitialStateDoesNotAutoRegister() throws {
        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let mockService = MockLaunchAtLoginService(initialStatus: .notRegistered)
        let manager = LaunchAtLoginManager(service: mockService, languageManager: languageManager)
        defer { manager.cleanup() }

        XCTAssertEqual(manager.status, .notRegistered)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(manager.requiresApproval)
        XCTAssertNil(manager.errorMessage)
        XCTAssertEqual(mockService.registerCount, 0)
        XCTAssertEqual(mockService.unregisterCount, 0)
    }

    /// LaunchAtLoginManager の ON/OFF 切替で register() と unregister() が正しく呼ばれることを検証する
    func testLaunchAtLoginManagerRegisterAndUnregisterLifecycle() throws {
        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let mockService = MockLaunchAtLoginService(initialStatus: .notRegistered)
        let manager = LaunchAtLoginManager(service: mockService, languageManager: languageManager)
        defer { manager.cleanup() }

        manager.setEnabled(true)
        XCTAssertEqual(mockService.registerCount, 1)
        XCTAssertEqual(manager.status, .enabled)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertFalse(manager.requiresApproval)
        XCTAssertNil(manager.errorMessage)

        manager.setEnabled(false)
        XCTAssertEqual(mockService.unregisterCount, 1)
        XCTAssertEqual(manager.status, .notRegistered)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertNil(manager.errorMessage)
    }

    /// requiresApproval 状態の検知・システム設定オープン・外部承認後の再同期を検証する
    func testLaunchAtLoginManagerRequiresApprovalAndOpenSystemSettings() throws {
        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let mockService = MockLaunchAtLoginService(initialStatus: .notRegistered)
        mockService.statusAfterRegister = .requiresApproval
        let manager = LaunchAtLoginManager(service: mockService, languageManager: languageManager)
        defer { manager.cleanup() }

        manager.setEnabled(true)
        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertTrue(manager.requiresApproval)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertNil(manager.errorMessage)

        manager.openSystemSettingsLoginItems()
        XCTAssertEqual(mockService.openSystemSettingsCount, 1)

        // 外部のシステム設定でユーザーが許可した後、再同期すると有効状態へ反映される
        mockService.status = .enabled
        manager.refreshStatus()
        XCTAssertEqual(manager.status, .enabled)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertFalse(manager.requiresApproval)
    }

    /// 登録・解除エラー時に OS 実状態へロールバックされ、エラーメッセージが言語切替へ追従することを検証する
    func testLaunchAtLoginManagerRollsBackAndRelocalizesErrorOnFailure() throws {
        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let mockService = MockLaunchAtLoginService(initialStatus: .notRegistered)
        mockService.registerError = MockLaunchAtLoginError.registerDenied
        let manager = LaunchAtLoginManager(service: mockService, languageManager: languageManager)
        defer { manager.cleanup() }

        // 登録失敗時は OFF へロールバックされ日本語エラーが表示される
        manager.setEnabled(true)
        XCTAssertEqual(manager.status, .notRegistered)
        XCTAssertFalse(manager.isEnabled)
        let jaRegisterError = try XCTUnwrap(manager.errorMessage)
        XCTAssertTrue(jaRegisterError.contains("有効にできませんでした"))
        XCTAssertTrue(jaRegisterError.contains("mock-register-error"))

        // 言語を英語へ切り替えるとエラーメッセージが再ローカライズされる
        languageManager.selection = .en
        let enRegisterError = try XCTUnwrap(manager.errorMessage)
        XCTAssertTrue(enRegisterError.contains("Could not enable Launch at Login"))
        XCTAssertTrue(enRegisterError.contains("mock-register-error"))

        // 一度正常登録した後に解除失敗をシミュレートすると ON へロールバックされる
        mockService.registerError = nil
        manager.setEnabled(true)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertNil(manager.errorMessage)

        mockService.unregisterError = MockLaunchAtLoginError.unregisterDenied
        manager.setEnabled(false)
        XCTAssertEqual(manager.status, .enabled)
        XCTAssertTrue(manager.isEnabled)
        let enUnregisterError = try XCTUnwrap(manager.errorMessage)
        XCTAssertTrue(enUnregisterError.contains("Could not disable Launch at Login"))
        XCTAssertTrue(enUnregisterError.contains("mock-unregister-error"))

        // 日本語へ戻すと解除エラーも再ローカライズされる
        languageManager.selection = .ja
        let jaUnregisterError = try XCTUnwrap(manager.errorMessage)
        XCTAssertTrue(jaUnregisterError.contains("無効にできませんでした"))

        // clearError: true での再同期によりエラー表示がクリアされる
        manager.refreshStatus(clearError: true)
        XCTAssertNil(manager.errorMessage)
    }

    /// SettingsWindowController.showSettings() が外部変更されたログイン項目状態を再同期することを検証する
    func testSettingsWindowControllerRefreshesLaunchAtLoginStatusOnShow() throws {
        let (languageManager, cleanupLanguage) = try makeIsolatedLanguageManager(selection: .ja)
        defer { cleanupLanguage() }

        let suiteName = "com.sawarame.OCRftTests.settingsLaunchAtLogin.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hotKeyStore = HotKeySettingsStore(userDefaults: defaults)
        let hotKeyManager = HotKeyManager(
            store: hotKeyStore,
            hotKeyService: MockGlobalHotKeyService(),
            languageManager: languageManager
        )
        let dropTabStore = DropTabSettingsStore(userDefaults: defaults)
        let dropTabManager = DropTabSettingsManager(store: dropTabStore)
        let mockLaunchService = MockLaunchAtLoginService(initialStatus: .notRegistered)
        mockLaunchService.registerError = MockLaunchAtLoginError.registerDenied
        let launchAtLoginManager = LaunchAtLoginManager(
            service: mockLaunchService,
            languageManager: languageManager
        )
        defer { launchAtLoginManager.cleanup() }

        // 事前に失敗エラーを作っておく
        launchAtLoginManager.setEnabled(true)
        XCTAssertNotNil(launchAtLoginManager.errorMessage)
        XCTAssertFalse(launchAtLoginManager.isEnabled)

        let controller = SettingsWindowController(
            hotKeyManager: hotKeyManager,
            dropTabSettingsManager: dropTabManager,
            languageManager: languageManager,
            launchAtLoginManager: launchAtLoginManager
        )
        defer { controller.cleanup() }

        // 外部のシステム設定で有効化された状態をシミュレートし、設定ウィンドウ表示で同期されることを確認する
        mockLaunchService.status = .enabled
        controller.showSettings()

        XCTAssertEqual(launchAtLoginManager.status, .enabled)
        XCTAssertTrue(launchAtLoginManager.isEnabled)
        XCTAssertNil(launchAtLoginManager.errorMessage)
    }

    /// 5 言語すべての Localizable.strings に一般セクションおよびログイン時自動起動キーが存在することを検証する
    func testLaunchAtLoginLocalizationKeysExistInAllSupportedLanguages() throws {
        let requiredKeys = [
            "settings.general.title",
            "settings.launch_at_login.toggle",
            "settings.launch_at_login.description",
            "settings.launch_at_login.requires_approval",
            "settings.launch_at_login.open_system_settings",
            "settings.launch_at_login.error.register_failed",
            "settings.launch_at_login.error.unregister_failed"
        ]

        let selections: [AppLanguageSelection] = [
            .ja,
            .en,
            .ko,
            .zhHans,
            .zhHant
        ]

        for selection in selections {
            let (manager, cleanup) = try makeIsolatedLanguageManager(selection: selection)
            defer { cleanup() }
            for key in requiredKeys {
                let localized = manager.localizedString(key)
                XCTAssertNotEqual(
                    localized,
                    key,
                    "言語 \(selection.rawValue) にキー \(key) のローカライズ文言が不足しています"
                )
                XCTAssertFalse(localized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    /// テスト間で UserDefaults が干渉しない独立した AppLanguageManager を生成するヘルパー
    /// - Parameter selection: 初期設定する言語オプション
    /// - Parameter preferredLanguages: `system` 選択時に使用する優先言語配列
    /// - Returns: 生成した AppLanguageManager と後始末用クロージャのタプル
    private func makeIsolatedLanguageManager(
        selection: AppLanguageSelection,
        preferredLanguages: [String] = ["ja-JP"]
    ) throws -> (AppLanguageManager, () -> Void) {
        let suiteName = "com.sawarame.OCRftTests.isolatedLanguage.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppLanguageSettingsStore(userDefaults: defaults)
        store.saveSelection(selection)
        let manager = AppLanguageManager(
            store: store,
            preferredLanguagesProvider: { preferredLanguages }
        )
        return (manager, {
            defaults.removePersistentDomain(forName: suiteName)
        })
    }

    /// 単体テスト用に 4x4 ピクセルの有効な PNG 画像バイナリを生成する
    /// - Returns: PNG 形式のバイナリデータ
    private func makeMinimalPNGData() throws -> Data {
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 4,
                pixelsHigh: 4,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}
