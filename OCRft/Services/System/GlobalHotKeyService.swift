import Carbon.HIToolbox
import Foundation

/// グローバルホットキー登録・イベントハンドラ設定時に発生し得るエラー
enum GlobalHotKeyError: Error, Equatable, LocalizedError {
    /// Carbon イベントハンドラの登録失敗
    case eventHandlerInstallFailed(OSStatus)
    /// RegisterEventHotKey によるホットキー登録失敗
    case registrationFailed(OSStatus)

    /// ユーザーに表示する日本語エラーメッセージ
    /// - Returns: エラーの詳細説明文字列
    var errorDescription: String? {
        switch self {
        case .eventHandlerInstallFailed(let status):
            return "ホットキーイベントの監視を開始できませんでした（コード: \(status)）。"
        case .registrationFailed(let status):
            return "グローバルショートカットを登録できませんでした（コード: \(status)）。他のアプリやシステム設定と競合している可能性があります。"
        }
    }
}

/// グローバルホットキーの OS 登録・解除を抽象化するプロトコル（単体テスト時の差し替え用）
@MainActor
protocol GlobalHotKeyManaging: AnyObject {
    /// ホットキー押下時に呼び出されるコールバック
    var onHotKeyPressed: (@MainActor () -> Void)? { get set }

    /// 指定ショートカットを OS にグローバルホットキーとして登録する
    /// - Parameter shortcut: 登録対象のショートカット
    func register(_ shortcut: HotKeyShortcut) throws

    /// 現在登録されているグローバルホットキーを解除する
    func unregister()
}

/// Carbon（HIToolbox）の RegisterEventHotKey / UnregisterEventHotKey を用いたグローバルホットキー管理サービス
@MainActor
final class CarbonGlobalHotKeyService: GlobalHotKeyManaging {
    /// OCRft 固有の Carbon ホットキーシグネチャ（'OCRF'）
    private static let hotKeySignature: OSType = 0x4F435246
    /// ホットキー識別子
    private static let hotKeyIdentifier: UInt32 = 1

    /// ホットキー押下時に実行されるコールバック
    var onHotKeyPressed: (@MainActor () -> Void)?

    /// 登録中の Carbon イベントハンドラ参照（deinit 解放のため nonisolated(unsafe) を付与）
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    /// 登録中の Carbon ホットキー参照（deinit 解放のため nonisolated(unsafe) を付与）
    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?

    /// CarbonGlobalHotKeyService を初期化する
    init() {}

    /// インスタンス破棄時に残存するホットキーおよびイベントハンドラを確実に解放する
    deinit {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    /// 指定ショートカットを Carbon のグローバルホットキーとして登録する
    /// - Parameter shortcut: 登録するグローバルショートカット
    func register(_ shortcut: HotKeyShortcut) throws {
        try installEventHandlerIfNeeded()
        unregister()

        let hotKeyID = EventHotKeyID(
            signature: Self.hotKeySignature,
            id: Self.hotKeyIdentifier
        )
        var createdRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers.carbonFlags,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &createdRef
        )

        guard status == noErr, let createdRef else {
            throw GlobalHotKeyError.registrationFailed(status)
        }
        hotKeyRef = createdRef
    }

    /// 現在登録中のグローバルホットキーを解除する
    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    /// アプリ終了時にホットキーおよびイベントハンドラを明示的にすべて解放する
    func invalidate() {
        unregister()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    /// kEventHotKeyPressed を受信する Carbon イベントハンドラを未登録の場合のみインストールする
    private func installEventHandlerIfNeeded() throws {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var installedRef: EventHandlerRef?
        let userData = Unmanaged.passUnretained(self).toOpaque()

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.carbonHotKeyCallback,
            1,
            &eventSpec,
            userData,
            &installedRef
        )

        guard status == noErr, let installedRef else {
            throw GlobalHotKeyError.eventHandlerInstallFailed(status)
        }
        eventHandlerRef = installedRef
    }

    /// メインアクター上でホットキー押下コールバックを安全に通知する
    private func notifyHotKeyPressed() {
        onHotKeyPressed?()
    }

    /// Carbon から直接呼び出される C 互換イベントコールバック関数
    private static let carbonHotKeyCallback: EventHandlerUPP = { _, eventRef, userData in
        guard let eventRef, let userData else {
            return OSStatus(eventNotHandledErr)
        }

        var receivedID = EventHotKeyID()
        let paramStatus = GetEventParameter(
            eventRef,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &receivedID
        )

        guard
            paramStatus == noErr,
            receivedID.signature == CarbonGlobalHotKeyService.hotKeySignature,
            receivedID.id == CarbonGlobalHotKeyService.hotKeyIdentifier
        else {
            return OSStatus(eventNotHandledErr)
        }

        let service = Unmanaged<CarbonGlobalHotKeyService>.fromOpaque(userData).takeUnretainedValue()
        Task { @MainActor in
            service.notifyHotKeyPressed()
        }
        return noErr
    }
}
