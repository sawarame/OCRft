# Changelog

このプロジェクトの主な変更点はこのファイルに記録されます。

フォーマットは [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) に基づいており、バージョニングは [Semantic Versioning](https://semver.org/spec/v2.0.0.html) に準拠しています。
各項目には対応する GitHub Pull Request および Issue へのリンクを記載しており、開発者および AI エージェントが過去の変更履歴や設計背景を迅速に追跡できます。

## [Unreleased]
> **Status**: Unreleased（未タグ付け・未公開）

## [v0.1.2] - 2026-12-02
> **Status**: Tagged only — GitHub Release 未公開（Tag: `v0.1.2`）

### Added
- **プレビューリッチテキスト編集**: Markdown / HTML プレビュー画面（`WKWebView`）を直接編集可能にし、書式ツールバー・リンク入力ポップオーバー・プレーンテキストペースト・DOM から Markdown / クリーン HTML への逆変換同期（モード切替およびコピー直前のフラッシュ同期、フォーマット切替時の編集保持を含む）を追加 ([PR #24](https://github.com/sawarame/OCRft/pull/24), [Issue #23](https://github.com/sawarame/OCRft/issues/23))
- **ポップアップ自動クローズ**: メインポップアップ表示中に領域外クリックまたは別アプリ・ウィンドウへのフォーカス移動で自動的に閉じる機能を追加（`NSOpenPanel` 表示中・右クリックメニュー表示中の誤クローズ防止およびステータスバー二重トグル抑止を含む） ([PR #21](https://github.com/sawarame/OCRft/pull/21), [Issue #19](https://github.com/sawarame/OCRft/issues/19))
- **ゴールデンテスト基盤**: 実画像を `VisionOCRService` → `LayoutAnalyzer` へ通して生成される Markdown / HTML 出力を期待ファイル（`expected.md` / `expected.html`）と完全一致比較するゴールデンテスト基盤（`GoldenFixtureLoader` / `GoldenOutputComparator` / `GoldenOCRComparisonTests`）を追加 ([PR #22](https://github.com/sawarame/OCRft/pull/22), [Issue #20](https://github.com/sawarame/OCRft/issues/20))

## [v0.1.1] - 2026-11-28
> **Status**: Tagged only — GitHub Release 未公開（Tag: `v0.1.1`）

### Added
- **Markdown / HTML プレビュー**: メインドロワーで Markdown / HTML 出力時にソース編集とレンダリングプレビューを切り替えられる機能を追加（外部依存なしの Markdown→HTML 変換・サニタイズ・CSP 適用・外部通信および JS 実行遮断のオフライン安全 `WKWebView` 表示） ([PR #18](https://github.com/sawarame/OCRft/pull/18), [Issue #16](https://github.com/sawarame/OCRft/issues/16))

### Changed
- **メインポップアップヘッダー**: 左上の標準ウィンドウ閉じるボタンと余分なタイトルバー余白を廃止してヘッダー右上に閉じる（`×`）ボタンを新設し、画像クリアボタンをゴミ箱アイコン（`trash`）へ変更 ([PR #17](https://github.com/sawarame/OCRft/pull/17), [Issue #15](https://github.com/sawarame/OCRft/issues/15))

## [v0.1.0] - 2026-11-28
> **Status**: Tagged only — GitHub Release 未公開（Tag: `v0.1.0`）

### Added
- **OCRft MVP**: 完全オフライン・App Sandbox 準拠の macOS メニューバー常駐 OCR ユーティリティアプリを新規作成（`OCRftCore` の `VisionOCRService` / `LayoutAnalyzer` による表・見出し・リスト・段落構造化、Markdown / HTML / Text 出力、バウンディングボックス付き画像プレビュー、クリップボード連携・キーボードショートカット対応ドロワー UI） ([PR #2](https://github.com/sawarame/OCRft/pull/2), [Issue #1](https://github.com/sawarame/OCRft/issues/1))
- **グローバルショートカット・設定画面**: 他アプリ作業中からワンアクションでドロワーを前面表示しクリップボード画像を自動解析するグローバルショートカット（既定 `⌥⇧O`、Carbon `RegisterEventHotKey`）と、キーレコーダー付き設定画面（`SettingsView`）を追加 ([PR #6](https://github.com/sawarame/OCRft/pull/6), [Issue #3](https://github.com/sawarame/OCRft/issues/3))
- **画面端ドロップタブ**: 画像ドラッグ開始時に画面端へフォーカスを奪わずスライドインする Dropover 風ドロップタブと、ドロップによる即時 OCR 解析および設定画面での表示位置（右端／左端）・ON/OFF 切替機能を追加 ([PR #7](https://github.com/sawarame/OCRft/pull/7), [Issue #4](https://github.com/sawarame/OCRft/issues/4))
- **アプリアイコン**: 全 10 サイズ（16px〜1024px）の macOS 用 `AppIcon.appiconset` と、外部依存なしの Swift 再生成スクリプト（`scripts/generate_app_icon.swift`）を追加 ([PR #8](https://github.com/sawarame/OCRft/pull/8), [Issue #5](https://github.com/sawarame/OCRft/issues/5))
- **クリップボード画像検知起動タブ**: スクリーンショット等の新規クリップボード画像を軽量ポーリング（`ClipboardImageMonitor`）で検知し、フォーカスを奪わずに画面端へ 5 秒間起動タブを表示してワンクリックで OCR 解析を開始できる機能を追加 ([PR #10](https://github.com/sawarame/OCRft/pull/10), [Issue #9](https://github.com/sawarame/OCRft/issues/9))
- **多言語対応・OCR 言語連動**: 日本語・英語・中国語（簡体字・繁体字）・韓国語の 5 言語ローカライズ（OS 優先言語の自動判定・英語フォールバック）、再起動不要の設定画面言語切替、および Vision OCR 認識言語優先順の自動連動を追加 ([PR #12](https://github.com/sawarame/OCRft/pull/12), [Issue #11](https://github.com/sawarame/OCRft/issues/11))
- **Mac App Store リリース CI**: Universal Binary（`arm64` + `x86_64`）ビルド・テスト・Cloud Signing による App Store Connect アップロードを行う GitHub Actions ワークフロー（`.github/workflows/release-appstore.yml`）、`VERSION` 管理、`ci/ExportOptions.plist`、およびセットアップ手順書（`docs/appstore-release-setup.md`）を追加 ([PR #14](https://github.com/sawarame/OCRft/pull/14), [Issue #13](https://github.com/sawarame/OCRft/issues/13))

[Unreleased]: https://github.com/sawarame/OCRft/compare/v0.1.2...HEAD
[v0.1.2]: https://github.com/sawarame/OCRft/compare/v0.1.1...v0.1.2
[v0.1.1]: https://github.com/sawarame/OCRft/compare/v0.1.0...v0.1.1
[v0.1.0]: https://github.com/sawarame/OCRft/releases/tag/v0.1.0
