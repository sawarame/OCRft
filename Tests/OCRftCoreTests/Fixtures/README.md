# OCR ゴールデンテスト用フィクスチャ

このディレクトリ配下にテストケース用サブディレクトリを配置すると、`swift test` 実行時に `GoldenOCRComparisonTests` が自動で全ケースを検出し、`VisionOCRService` → `LayoutAnalyzer` の出力（`StructuredDocument.markdown` / `StructuredDocument.html`）を期待ファイルと完全一致で比較します。

## ディレクトリ構成規約

```text
Tests/OCRftCoreTests/Fixtures/
├── README.md                  # 直下の通常ファイルや '.' 始まりの隠し項目は無視されます
├── table_basic/               # ケース名（ディレクトリ名の昇順で実行）
│   ├── input.png              # 必須（1 枚のみ）
│   ├── expected.md            # 必須（UTF-8）
│   ├── expected.html          # 必須（UTF-8）
│   └── config.json            # 任意（UTF-8 JSON）
└── document_basic/
    ├── input.png
    ├── expected.md
    └── expected.html
```

## 各ファイルのルール

| ファイル | 必須/任意 | 説明 |
| :--- | :--- | :--- |
| `input.<ext>` | **必須（1 枚のみ）** | OCR 入力画像。対応拡張子: `png`, `jpg`, `jpeg`, `tiff`, `tif`, `webp`, `heic`（大文字・小文字不問）。0 枚または 2 枚以上ある場合はテスト失敗になります。 |
| `expected.md` | **必須** | `StructuredDocument.markdown` の期待出力（UTF-8）。改行コード（`\r\n` / `\r` → `\n`）と末尾改行のみ正規化して完全一致を比較します。 |
| `expected.html` | **必須** | `StructuredDocument.html` の期待出力（UTF-8）。改行コードと末尾改行のみ正規化して完全一致を比較します。 |
| `config.json` | 任意 | ケースごとの OCR 認識オプションを上書き指定します。省略時は `VisionOCRService` の既定値（`recognitionLanguages: ["ja-JP", "en-US"]`, `usesLanguageCorrection: true`）を使用します。 |

### `config.json` の書式例

すべてのフィールドは任意です。`recognitionLanguages` が省略または空配列の場合は既定値が使われます。

```json
{
  "recognitionLanguages": ["ja-JP", "en-US"],
  "usesLanguageCorrection": true
}
```

## 新規テストケースの追加手順

1. `Tests/OCRftCoreTests/Fixtures/<わかりやすいケース名>/` ディレクトリを作成する。
2. 対象画像を `input.png`（または対応する拡張子）として配置する。
3. 期待される出力を `expected.md` と `expected.html` に保存する。
4. 必要に応じて `config.json` を追加する（英語専用や中国語・韓国語など認識言語を指定したい場合）。
5. プロジェクトルートで `swift test` を実行し、全ケースがパスすることを確認する（テストコードの変更は不要です）。
