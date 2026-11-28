import Foundation
import Observation

/// OCRft が正式サポートする表示言語ロケールを表す列挙型
enum AppSupportedLanguage: String, CaseIterable, Identifiable, Sendable, Equatable {
    /// 日本語
    case ja = "ja"
    /// 英語（非対応言語時の既定フォールバック先）
    case en = "en"
    /// 中国語（簡体字）
    case zhHans = "zh-Hans"
    /// 中国語（繁体字）
    case zhHant = "zh-Hant"
    /// 韓国語
    case ko = "ko"

    /// 非対応言語時にフォールバックする既定言語（英語）
    static let fallbackLanguage: AppSupportedLanguage = .en

    /// Identifiable 準拠用の一意 ID
    /// - Returns: ロケール識別子文字列
    var id: String { rawValue }

    /// どの言語を選択中でも迷わず切り替えられるネイティブ言語表記を返す
    /// - Returns: 各言語のネイティブ表示名
    var nativeDisplayName: String {
        switch self {
        case .ja:
            return "日本語"
        case .en:
            return "English"
        case .zhHans:
            return "简体中文"
        case .zhHant:
            return "繁體中文"
        case .ko:
            return "한국어"
        }
    }

    /// 現在の表示言語を最優先に配置した Vision OCR 認識言語コード一覧を返す
    /// - Returns: 先頭に現在言語を配置した Vision 認識言語コード配列
    var ocrRecognitionLanguages: [String] {
        switch self {
        case .ja:
            return ["ja-JP", "en-US", "zh-Hans", "zh-Hant", "ko-KR"]
        case .en:
            return ["en-US", "ja-JP", "zh-Hans", "zh-Hant", "ko-KR"]
        case .zhHans:
            return ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]
        case .zhHant:
            return ["zh-Hant", "zh-Hans", "en-US", "ja-JP", "ko-KR"]
        case .ko:
            return ["ko-KR", "en-US", "ja-JP", "zh-Hans", "zh-Hant"]
        }
    }

    /// システムの優先言語一覧から最初に対応言語へ一致するロケールを解決する（未一致時は英語へフォールバック）
    /// - Parameter preferredLanguages: 評価対象の優先言語コード一覧（例: `Locale.preferredLanguages`）
    /// - Returns: 解決された AppSupportedLanguage
    static func resolve(preferredLanguages: [String]) -> AppSupportedLanguage {
        for rawIdentifier in preferredLanguages {
            if let matched = match(languageIdentifier: rawIdentifier) {
                return matched
            }
        }
        return fallbackLanguage
    }

    /// 単一の言語識別子を対応言語へマッピングする
    /// - Parameter languageIdentifier: BCP 47 形式等の言語識別子（例: `"ja-JP"`, `"zh-Hant-TW"`, `"ko_KR"`）
    /// - Returns: 対応言語に一致した場合は該当ケース、非対応言語の場合は nil
    static func match(languageIdentifier: String) -> AppSupportedLanguage? {
        let normalized = languageIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        guard !normalized.isEmpty else { return nil }

        let components = normalized.split(separator: "-").map(String.init)
        guard let primaryLanguage = components.first else { return nil }

        switch primaryLanguage {
        case "ja":
            return .ja
        case "en":
            return .en
        case "ko":
            return .ko
        case "zh":
            let subtags = Set(components.dropFirst())
            // 繁体字スクリプトまたは台湾・香港・マカオ地域は繁体字へ割り当てる
            if !subtags.isDisjoint(with: ["hant", "tw", "hk", "mo"]) {
                return .zhHant
            }
            return .zhHans
        default:
            return nil
        }
    }
}

/// 設定画面で選択可能な言語設定オプション（「システム設定に従う」または明示言語）を表す列挙型
enum AppLanguageSelection: String, CaseIterable, Identifiable, Sendable, Equatable {
    /// macOS のシステム優先言語に従う（既定値）
    case system = "system"
    /// 日本語を明示指定
    case ja = "ja"
    /// 英語を明示指定
    case en = "en"
    /// 中国語（簡体字）を明示指定
    case zhHans = "zh-Hans"
    /// 中国語（繁体字）を明示指定
    case zhHant = "zh-Hant"
    /// 韓国語を明示指定
    case ko = "ko"

    /// 既定の言語設定（システム設定に従う）
    static let defaultSelection: AppLanguageSelection = .system

    /// Identifiable 準拠用の一意 ID
    /// - Returns: rawValue 文字列
    var id: String { rawValue }

    /// 現在の選択肢から実際に使用する対応言語を解決する
    /// - Parameter preferredLanguages: `system` 選択時に参照する優先言語一覧
    /// - Returns: 解決された AppSupportedLanguage
    func resolvedLanguage(preferredLanguages: [String] = Locale.preferredLanguages) -> AppSupportedLanguage {
        switch self {
        case .system:
            return AppSupportedLanguage.resolve(preferredLanguages: preferredLanguages)
        case .ja:
            return .ja
        case .en:
            return .en
        case .zhHans:
            return .zhHans
        case .zhHant:
            return .zhHant
        case .ko:
            return .ko
        }
    }

    /// 明示指定された対応言語を返す（`system` の場合は nil）
    /// - Returns: 明示指定言語、または nil
    var explicitLanguage: AppSupportedLanguage? {
        switch self {
        case .system:
            return nil
        case .ja:
            return .ja
        case .en:
            return .en
        case .zhHans:
            return .zhHans
        case .zhHant:
            return .zhHant
        case .ko:
            return .ko
        }
    }
}

/// アプリ言語設定を UserDefaults へ永続化するストア
@MainActor
final class AppLanguageSettingsStore {
    /// 既定の UserDefaults キー接頭辞
    static let defaultKeyPrefix = "ocrft.language"

    /// 永続化先の UserDefaults インスタンス
    private let userDefaults: UserDefaults
    /// 言語選択肢の保存キー
    private let selectionKey: String

    /// AppLanguageSettingsStore を初期化する
    /// - Parameter userDefaults: 保存先として使用する UserDefaults（テスト時は専用スイートを注入可能）
    /// - Parameter keyPrefix: 保存キーの接頭辞
    init(
        userDefaults: UserDefaults = .standard,
        keyPrefix: String = AppLanguageSettingsStore.defaultKeyPrefix
    ) {
        self.userDefaults = userDefaults
        self.selectionKey = "\(keyPrefix).selection"
    }

    /// 保存済みの言語設定を読み込む（未保存・不正値時は既定の `.system` へ安全にフォールバックする）
    /// - Returns: 読み込まれた AppLanguageSelection
    func loadSelection() -> AppLanguageSelection {
        guard let rawValue = userDefaults.string(forKey: selectionKey),
              let parsed = AppLanguageSelection(rawValue: rawValue) else {
            return .defaultSelection
        }
        return parsed
    }

    /// 言語設定を UserDefaults へ保存する
    /// - Parameter selection: 保存する言語設定
    func saveSelection(_ selection: AppLanguageSelection) {
        userDefaults.set(selection.rawValue, forKey: selectionKey)
    }
}

/// アプリの表示言語および OCR 優先言語の状態監視・永続化・即時ローカライズ文字列取得を一元管理するマネージャ
@MainActor
@Observable
final class AppLanguageManager {
    /// 設定画面で選択されている言語オプション
    var selection: AppLanguageSelection {
        didSet {
            guard selection != oldValue else { return }
            store.saveSelection(selection)
            refreshResolvedLanguage(notifyAlways: true)
        }
    }

    /// 現在アプリ全体へ適用されている解決済み言語
    private(set) var resolvedLanguage: AppSupportedLanguage

    /// 言語変更時に購読者へ通知するためのリスナー辞書
    @ObservationIgnored
    private var changeListeners: [UUID: @MainActor (AppSupportedLanguage) -> Void] = [:]
    /// 設定永続化ストア
    @ObservationIgnored
    private let store: AppLanguageSettingsStore
    /// ローカライズリソース（`*.lproj`）を検索するベースバンドル
    @ObservationIgnored
    private let resourceBundle: Bundle
    /// システム優先言語一覧を取得するプロバイダ（テスト時に差し替え可能）
    @ObservationIgnored
    private let preferredLanguagesProvider: () -> [String]
    /// システムロケール変更通知の監視トークン（deinit 解放のため nonisolated(unsafe) を付与）
    @ObservationIgnored
    nonisolated(unsafe) private var localeObserver: NSObjectProtocol?

    /// AppLanguageManager を初期化する
    /// - Parameter store: 言語設定の永続化ストア
    /// - Parameter resourceBundle: `*.lproj` リソースを保持するバンドル（既定はアプリバンドル）
    /// - Parameter preferredLanguagesProvider: システム優先言語一覧を返すクロージャ（既定は `Locale.preferredLanguages`）
    init(
        store: AppLanguageSettingsStore = AppLanguageSettingsStore(),
        resourceBundle: Bundle = .main,
        preferredLanguagesProvider: @escaping () -> [String] = { Locale.preferredLanguages }
    ) {
        self.store = store
        self.resourceBundle = resourceBundle
        self.preferredLanguagesProvider = preferredLanguagesProvider
        let initialSelection = store.loadSelection()
        self.selection = initialSelection
        self.resolvedLanguage = initialSelection.resolvedLanguage(
            preferredLanguages: preferredLanguagesProvider()
        )

        self.localeObserver = NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshResolvedLanguage(notifyAlways: false)
            }
        }
    }

    /// 通知オブザーバーを確実に解放する
    deinit {
        if let localeObserver {
            NotificationCenter.default.removeObserver(localeObserver)
        }
    }

    /// 現在の解決済み言語に対応する Vision OCR 認識言語コード配列を返す
    /// - Returns: 優先順位付きの Vision 認識言語コード配列
    var ocrRecognitionLanguages: [String] {
        resolvedLanguage.ocrRecognitionLanguages
    }

    /// 現在の解決済み言語に対応する Locale を返す
    /// - Returns: 解決済み言語の Locale
    var currentLocale: Locale {
        Locale(identifier: resolvedLanguage.rawValue)
    }

    /// 言語変更イベントを受け取るリスナーを登録する
    /// - Parameter listener: 言語変更時に新しい解決済み言語を受け取るコールバック
    /// - Returns: 登録解除に使用できるトークン UUID
    @discardableResult
    func addLanguageChangeListener(
        _ listener: @escaping @MainActor (AppSupportedLanguage) -> Void
    ) -> UUID {
        let token = UUID()
        changeListeners[token] = listener
        return token
    }

    /// 登録済みの言語変更リスナーを解除する
    /// - Parameter token: 登録時に返却されたトークン UUID
    func removeLanguageChangeListener(_ token: UUID) {
        changeListeners.removeValue(forKey: token)
    }

    /// 選択オプションを表示用ラベル文字列へ変換する（各言語はネイティブ表記、システム設定のみ現在言語でローカライズ）
    /// - Parameter option: 表示対象の言語選択オプション
    /// - Returns: ピッカー等へ表示するラベル文字列
    func displayName(for option: AppLanguageSelection) -> String {
        if let explicit = option.explicitLanguage {
            return explicit.nativeDisplayName
        }
        return localizedString("settings.language.system")
    }

    /// 指定キーに対応する現在言語のローカライズ済み文字列を返す
    /// - Parameter key: `Localizable.strings` のキー文字列
    /// - Returns: 解決済み言語の文字列（未定義時は英語フォールバック、それも未定義ならキー文字列）
    func localizedString(_ key: String) -> String {
        localizedString(key, for: resolvedLanguage)
    }

    /// 書式指定子を含むローカライズ済み文字列を現在言語でフォーマットして返す
    /// - Parameter key: `Localizable.strings` のキー文字列
    /// - Parameter arguments: `String(format:)` に渡す可変長引数
    /// - Returns: フォーマット済みのローカライズ文字列
    func localizedString(_ key: String, _ arguments: any CVarArg...) -> String {
        localizedString(key, arguments: arguments)
    }

    /// 書式指定子を含むローカライズ済み文字列を引数配列でフォーマットして返す
    /// - Parameter key: `Localizable.strings` のキー文字列
    /// - Parameter arguments: `String(format:)` に渡す引数配列
    /// - Returns: フォーマット済みのローカライズ文字列
    func localizedString(_ key: String, arguments: [any CVarArg]) -> String {
        let format = localizedString(key)
        return String(format: format, locale: currentLocale, arguments: arguments)
    }

    /// 任意の対応言語バンドルから指定キーの文字列を取得する（テストおよびフォールバック参照用）
    /// - Parameter key: `Localizable.strings` のキー文字列
    /// - Parameter language: 取得対象の対応言語
    /// - Returns: ローカライズされた文字列
    func localizedString(_ key: String, for language: AppSupportedLanguage) -> String {
        let missingSentinel = "__OCRFT_MISSING_LOCALIZED_KEY__"

        if let targetBundle = localizationBundle(for: language) {
            let value = targetBundle.localizedString(forKey: key, value: missingSentinel, table: nil)
            if value != missingSentinel {
                return value
            }
        }

        if language != .fallbackLanguage,
           let fallbackBundle = localizationBundle(for: .fallbackLanguage) {
            let fallbackValue = fallbackBundle.localizedString(forKey: key, value: missingSentinel, table: nil)
            if fallbackValue != missingSentinel {
                return fallbackValue
            }
        }

        return resourceBundle.localizedString(forKey: key, value: key, table: nil)
    }

    /// 指定した対応言語に対応する `.lproj` バンドルを返す
    /// - Parameter language: 対象の対応言語
    /// - Returns: `.lproj` ディレクトリから生成した Bundle（存在しない場合は nil）
    func localizationBundle(for language: AppSupportedLanguage) -> Bundle? {
        if let path = resourceBundle.path(forResource: language.rawValue, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return nil
    }

    /// システム優先言語または現在選択に基づき `resolvedLanguage` を再評価し、必要に応じてリスナーへ通知する
    /// - Parameter notifyAlways: 解決結果が同一でも設定変更として通知する場合は true
    func refreshResolvedLanguage(notifyAlways: Bool = false) {
        let newResolved = selection.resolvedLanguage(preferredLanguages: preferredLanguagesProvider())
        let didChange = (newResolved != resolvedLanguage)
        resolvedLanguage = newResolved

        guard didChange || notifyAlways else { return }
        for listener in changeListeners.values {
            listener(newResolved)
        }
    }
}
