# OCRft

**OCRft** は、macOS のメニューバーに常駐する完全オフラインの OCR（文字認識）ユーティリティアプリです。  
Apple の Vision フレームワークを用いて端末内で画像を解析し、見出し・段落・リスト・表（テーブル）などのレイアウト構造を保ったまま **Markdown / HTML / プレーンテキスト** として出力・編集・コピーできます。

> **English Summary**  
> OCRft is a fully offline macOS menu bar OCR utility powered by Apple's Vision framework. It preserves document structure—including tables, headings, lists, and paragraphs—and outputs clean Markdown, HTML, or plain text with an interactive rich-text preview editor.

---

## 主な機能

- **完全オフライン・App Sandbox 準拠**  
  すべての文字認識とレイアウト解析を Mac 端末内で完結。画像やテキストが外部サーバーへ送信されることはありません。
- **レイアウト構造を保った OCR 出力**  
  表（テーブル）・見出し・リスト・段落を自動判別し、**Markdown / HTML / Text** 形式で出力します。
- **ソース編集 ＆ プレビューリッチテキスト編集**  
  Markdown / HTML のソーステキスト編集に加え、レンダリング済みプレビュー画面上で太字・斜体・見出し・リスト・引用・リンクなどを直接編集できます。
- **バウンディングボックス付き画像プレビュー**  
  元画像と認識領域を見比べながら認識結果を確認できます。
- **すばやい起動と画像入力（3 つの方法）**
  - **グローバルショートカット**（既定: `⌥⇧O`）：どのアプリで作業中でもワンアクションでパネルを開き、クリップボードの画像を自動解析します。
  - **画面端ドロップタブ**：他アプリから画像をドラッグ開始すると画面端にタブが現れ、そのままドロップして即座に OCR できます。
  - **クリップボード画像検知タブ**：スクリーンショット（`⌘⌃⇧4` など）や画像コピーを検知し、画面端のタブをワンクリックして OCR を開始できます。
- **5 言語対応・OCR 優先言語の自動連動**  
  日本語・英語・中国語（簡体字）・中国語（繁体字）・韓国語に対応。アプリの表示言語と OCR 認識の優先言語を、再起動なしで即座に切り替えられます。

---

## インストール

### Mac App Store（おすすめ）

[Mac App Store から OCRft をダウンロード](https://apps.apple.com/jp/app/ocrft/id6840293706)

### Homebrew

```bash
brew install --cask sawarame/tap/ocrft
```

### GitHub Releases から直接ダウンロード

1. [GitHub Releases](https://github.com/sawarame/OCRft/releases) から最新の `OCRft-vX.Y.Z.zip` をダウンロードします。
2. 解凍して `OCRft.app` を `/Applications` フォルダへ移動します。

---

## 動作環境・対応形式

| 項目 | 内容 |
| :--- | :--- |
| **対応 OS** | macOS 14.0 (Sonoma) 以降 |
| **アーキテクチャ** | Apple Silicon / Intel（Universal Binary） |
| **対応画像形式** | PNG / JPEG / TIFF / WebP / HEIC / GIF / BMP 等（macOS 標準対応画像形式） |
| **出力形式** | Markdown / HTML / Text（プレーンテキスト） |
| **対応言語** | 日本語 / English / 简体中文 / 繁體中文 / 한국어 |

---

## 基本的な使い方

### 1. パネルを開く
- メニューバーの **OCRft アイコンをクリック** してドロワーパネルを開閉します（右クリックでメニュー表示）。
- または、任意のアプリで作業中にグローバルショートカット **`⌥⇧O`**（設定で変更可能）を押すとパネルが開き、クリップボードに新しい画像があれば自動で OCR を開始します。

### 2. 画像を読み込む
以下のいずれかの方法で画像を読み込みます。
1. パネル内へ画像を **ドラッグ＆ドロップ**
2. クリップボードから **`⌘V`** で貼り付け
3. **`⌘O`**（または「画像ファイルを選択...」）からファイルを選択
4. 他アプリから画像をドラッグした際に表示される **画面端ドロップタブ** へドロップ
5. 画像コピー後に画面端へ 5 秒間表示される **クリップボード起動タブ** をクリック

### 3. 確認・編集してコピーする
- 出力フォーマット（`Markdown` / `HTML` / `Text`）を切り替えます。
- Markdown / HTML では **ソース表示** と **プレビュー表示（リッチテキスト編集対応）** を切り替えられます。
- **`コピーして閉じる (⏎)`** を押すと結果がクリップボードへコピーされ、パネルが閉じます。

### 主なキーボードショートカット

| ショートカット | 動作 |
| :--- | :--- |
| `⌥⇧O`（変更可能） | どこからでもパネルを表示し、クリップボード画像を自動解析 |
| `⌘O` | 画像ファイルを開く |
| `⌘V` | クリップボードの画像を解析（テキスト編集中は通常のペースト） |
| `⏎` / `⌘⏎` | 結果をクリップボードにコピーしてパネルを閉じる |
| `Esc` | パネルを閉じる |
| `⌘,` | 設定画面を開く |
| `⌘Q` | OCRft を終了する |
| `⌘B` / `⌘I` / `⇧⌘X` / `⌘E` | プレビュー編集中に太字 / 斜体 / 取り消し線 / インラインコードを適用 |

### 設定項目（`⌘,`）
- **一般**:
  - **表示言語**: システム設定に従う / 日本語 / English / 简体中文 / 繁體中文 / 한국어
  - **ログイン時に自動起動**: Mac へのログイン時に OCRft を自動起動してメニューバーに常駐（macOS のログイン項目と連携）
- **グローバルショートカット**: 任意のキー組み合わせへ変更・デフォルト復元・無効化
- **画面端タブ**: ドラッグ時ドロップタブの ON/OFF、クリップボード画像検知タブの ON/OFF、表示位置（右端 / 左端）

---

## よくある質問（FAQ）

### Q. アプリを起動しても Dock にアイコンが表示されません
OCRft はメニューバー常駐アプリ（`LSUIElement`）として設計されているため、Dock にはアイコンが表示されません。画面右上の **メニューバーにある OCRft アイコン** から操作してください。

### Q. アクセシビリティ権限や画面収録権限は必要ですか？
いいえ、不要です。OCRft は App Sandbox 準拠の範囲で動作し、アクセシビリティ権限や画面収録権限を要求しません。

### Q. 読み込んだ画像や文字認識の結果は外部へ送信されますか？
いいえ、一切送信されません。OCR 処理とプレビュー表示はすべて端末内で完結します。詳細はプライバシーポリシーをご確認ください。

### Q. グローバルショートカットを登録できないと表示されます
macOS のシステムショートカットや他の常駐アプリとキーが競合している可能性があります。設定画面（`⌘,`）から別のキー組み合わせに変更してください。

---

## サポート・お問い合わせ / Support

不具合のご報告・ご質問・機能のご要望は、GitHub Issues よりお気軽にお寄せください。  
For bug reports, questions, or feature requests, please open an issue on GitHub Issues:

- **GitHub Issues（サポート窓口）**: https://github.com/sawarame/OCRft/issues

不具合をご報告いただく際は、差し支えない範囲で以下の情報を添えていただけると調査がスムーズです。
- ご利用の macOS バージョン（例: macOS 15.x）
- OCRft のバージョン（例: 0.1.2）
- 発生した現象と再現手順

---

## プライバシーポリシー / Privacy Policy

- **公開ページ**: https://ocrft.sawara.me/privacy-policy.html
- **リポジトリ内ファイル**: [docs/privacy-policy.html](docs/privacy-policy.html)

---

## 開発者向け情報

- **変更履歴**: [CHANGELOG.md](CHANGELOG.md)
- **Mac App Store / Homebrew リリース手順**: [docs/appstore-release-setup.md](docs/appstore-release-setup.md)
- **テスト実行**:
  ```bash
  swift test
  xcodebuild test -project OCRft.xcodeproj -scheme OCRft -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
  ```
