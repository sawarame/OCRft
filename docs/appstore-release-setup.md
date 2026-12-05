# OCRft リリース公開セットアップ手順（Mac App Store & Homebrew）

このドキュメントでは、GitHub Actions（`.github/workflows/release-appstore.yml`）から以下の 2 つの配信経路へ `OCRft` を自動公開するための事前準備と運用手順をまとめています。

1. **Mac App Store（Cloud Signing 方式）**: **App Store Connect API Key のみ** でビルド・自動署名し、App Store Connect（TestFlight / 審査提出用）へアップロード
2. **Homebrew（GitHub Releases + `sawarame/homebrew-tap`）**: **Developer ID Application 証明書** で署名し、Apple 公証（Notarization）＆ Staple 済みの ZIP を GitHub Release へ公開し、`sawarame/homebrew-tap` の `Casks/ocrft.rb` を自動更新

> **ワークフローファイル名について**
> App Store Connect のビルド番号（`CFBundleVersion`）に `${{ github.run_number }}` を使用しているため、連番を維持する目的でワークフローファイル名は `.github/workflows/release-appstore.yml` のまま運用します。

---

## 事前確認（OCRft の識別情報・構成ファイル）

| 項目 | 値 |
| :--- | :--- |
| **Apple Team ID** | `MATQ8H79M5` |
| **Bundle Identifier** | `com.sawarame.OCRft` |
| **対象プラットフォーム** | `macOS`（Universal Binary: `arm64` + `x86_64` / macOS 14.0 以降） |
| **GitHub リポジトリ** | `sawarame/OCRft` |
| **リリースワークフロー** | `.github/workflows/release-appstore.yml` |
| **エクスポート設定** | `ci/ExportOptions.plist` |
| **バージョン管理ファイル** | `VERSION`（`X.Y.Z` 形式） |

---

## 初回セットアップ チェックリスト

- [ ] **Step 1**: Apple Developer Portal で App ID（`com.sawarame.OCRft`）を登録（または登録済み確認）
- [ ] **Step 2**: App Store Connect で macOS アプリレコードを作成
- [ ] **Step 3**: App Store Connect API Key（チームキー）を確認または新規発行し、`.p8` を Base64 化
- [ ] **Step 4**: `sawarame/OCRft` の GitHub Secrets に Mac App Store 用 3 つ（および Homebrew 公開用 4 つ）のシークレットを登録
- [ ] **Step 5（Homebrew 公開時）**: `sawarame/homebrew-tap` に `Casks/ocrft.rb` を配置

---

## Step 1. Apple Developer Portal で App ID を登録する

すでに `com.sawarame.OCRft` が登録されている場合はスキップできます。

1. [Apple Developer - Certificates, Identifiers & Profiles (Identifiers)](https://developer.apple.com/account/resources/identifiers/list) を開きます。
2. 一覧に `com.sawarame.OCRft` が存在するか確認します。
3. 未登録の場合は、画面上部の **`+`** ボタンをクリックします。
4. **App IDs** を選択して **Continue** をクリックします。
5. **Select a type** で **App** を選択して **Continue** をクリックします。
6. 以下を入力します。
   - **Description**: `OCRft`
   - **Bundle ID**: **Explicit** を選択し、`com.sawarame.OCRft` と入力
   - **Capabilities**: 追加の有効化は不要です（App Sandbox はアプリ側の `OCRft/OCRft.entitlements` で有効化されます）
7. **Continue** → **Register** をクリックして登録を完了します。

---

## Step 2. App Store Connect でアプリを作成する

App Store Connect 側にアプリレコードがないと、CI からのアップロード時にエラーになります。

1. [App Store Connect](https://appstoreconnect.apple.com/) にサインインし、**アプリ（Apps）** を開きます。
2. 左上の **`+`** ボタン → **新規アプリ（New App）** をクリックします。
3. 以下の内容を入力して **作成（Create）** をクリックします。
   - **プラットフォーム**: `macOS` にチェック
   - **名前**: `OCRft`（既に他の開発者に使用されている場合は公開用の空き名称を入力）
   - **プライマリ言語**: `日本語`
   - **バンドル ID**: Step 1 で登録した `com.sawarame.OCRft` を選択
   - **SKU**: 任意の一意な文字列（例: `com.sawarame.OCRft`）
   - **ユーザーアクセス**: `フルアクセス`（デフォルトのままで問題ありません）

---

## Step 3. App Store Connect API Key を確認または新規発行する

1. [App Store Connect - ユーザーとアクセス](https://appstoreconnect.apple.com/access/integrations/api) を開きます。
2. **統合（Integrations）** → **App Store Connect API** → **チームキー（Team Keys）** タブを開きます。
   > **注意**: 個人キー（Individual Keys）ではなく、必ず **チームキー（Team Keys）** を使用してください。

### パターン A: 既存プロジェクト（Wintch 等）の API Key を流用する場合

以下の 3 条件をすべて満たす場合のみ流用できます。

1. **チームキー** であること
2. アクセス権（ロール）が **Admin** または **App Manager** であること
   - `Developer` 以下だと、Cloud Signing での配布証明書・プロビジョニングプロファイル自動管理時に権限エラーになる場合があります。
3. ダウンロード済みの `AuthKey_<KEY_ID>.p8` ファイル（またはその Base64 文字列）が手元に保管されていること

条件を満たしていれば、ページ上部の **Issuer ID**、対象の **Key ID**、および `.p8` ファイルをそのまま Step 4 で使用してください。満たさない場合はパターン B で新規発行します。

### パターン B: 新規に API Key を発行する場合

1. **チームキー** タブで **`+`**（API キーを生成）をクリックします。
2. 以下を入力して **生成（Generate）** をクリックします。
   - **名前**: 分かりやすい名称（例: `OCRft-CI-AppStore`）
   - **アクセス**: **Admin**（推奨）または **App Manager**
3. 生成後、以下の 3 つの情報を控えます。
   - **Issuer ID**: 画面上部に表示される UUID（例: `12345678-1234-1234-1234-1234567890ab`）
   - **Key ID**: 作成したキーの行に表示される 10 桁の英数字（例: `AB12CD34EF`）
   - **API キー（`.p8` ファイル）**: **「API キーをダウンロード」** をクリックして `AuthKey_<KEY_ID>.p8` を保存
     > **重要**: `.p8` ファイルは**一度しかダウンロードできません**。安全な場所（パスワードマネージャー等）に保管し、**リポジトリ内には絶対にコミットしないでください**。

### `.p8` ファイルを Base64 文字列へ変換する

macOS のターミナルで、ダウンロードした `.p8` ファイルに対して以下を実行します（改行なしでクリップボードにコピーされます）。

```bash
base64 -i ~/Downloads/AuthKey_<KEY_ID>.p8 | tr -d '\n' | pbcopy
```

※ファイルパスと `<KEY_ID>` は実際のファイル名に置き換えてください。

---

## Step 4. `sawarame/OCRft` の GitHub Secrets に登録する

登録が必要なシークレットは以下の 3 つです。

| Secret 名 | 設定する値 |
| :--- | :--- |
| `APP_STORE_CONNECT_API_KEY_BASE64` | Step 3 で Base64 化した `.p8` ファイルの文字列（改行なし） |
| `APP_STORE_CONNECT_KEY_ID` | Step 3 で控えた 10 桁の Key ID |
| `APP_STORE_CONNECT_ISSUER_ID` | Step 3 で控えた Issuer ID（UUID） |

### 方法 1: GitHub Web UI から登録する

1. [sawarame/OCRft の Actions Secrets 設定画面](https://github.com/sawarame/OCRft/settings/secrets/actions) を開きます。
2. **New repository secret** をクリックし、上記 3 つの Secret を順に登録します。

### 方法 2: `gh` CLI から登録する（おすすめ・ミス防止）

ローカルで `gh` にログイン済みであれば、ターミナルから直接登録できます。

```bash
# 1. .p8 を Base64 化してそのままシークレットへ登録
base64 -i ~/Downloads/AuthKey_<KEY_ID>.p8 | tr -d '\n' | gh secret set APP_STORE_CONNECT_API_KEY_BASE64 --repo sawarame/OCRft

# 2. Key ID を登録
printf '%s' '<YOUR_KEY_ID>' | gh secret set APP_STORE_CONNECT_KEY_ID --repo sawarame/OCRft

# 3. Issuer ID を登録
printf '%s' '<YOUR_ISSUER_ID>' | gh secret set APP_STORE_CONNECT_ISSUER_ID --repo sawarame/OCRft
```

### 登録確認

以下を実行し、3 つのシークレット名が一覧に表示されることを確認します。

```bash
gh secret list --repo sawarame/OCRft
```

期待される出力（既存の `ADD_TO_PROJECT_PAT` に加えて 3 件が追加されている状態）:

```text
ADD_TO_PROJECT_PAT
APP_STORE_CONNECT_API_KEY_BASE64
APP_STORE_CONNECT_ISSUER_ID
APP_STORE_CONNECT_KEY_ID
```

---

## Step 5. Homebrew 公開用の追加シークレットと Tap を準備する

Homebrew（`brew install --cask sawarame/tap/ocrft`）への自動公開を有効にするには、Step 4 の 3 つに加えて以下の 4 つの GitHub Secrets を `sawarame/OCRft` に登録します（Wintch と同じ値を使用できます）。

| Secret 名 | 設定する値 |
| :--- | :--- |
| `MACOS_CERT_BASE64` | Developer ID Application 証明書（`.p12`）を Base64 化した文字列（改行なし） |
| `MACOS_CERT_PASSWORD` | `.p12` ファイルのエクスポートパスワード |
| `MACOS_SIGN_IDENTITY` | 署名アイデンティティ（例: `Developer ID Application: Your Name (MATQ8H79M5)`） |
| `HOMEBREW_TAP_TOKEN` | `sawarame/homebrew-tap` への `contents: write` 権限を持つ GitHub PAT |

※ Apple 公証（`xcrun notarytool`）には、Step 4 で登録した `APP_STORE_CONNECT_API_KEY_BASE64` / `APP_STORE_CONNECT_KEY_ID` / `APP_STORE_CONNECT_ISSUER_ID` をそのまま流用します。

また、`sawarame/homebrew-tap` リポジトリに `Casks/ocrft.rb` が配置されている必要があります（リリース実行時に `version` と `sha256` が自動で書き換えられます）。

---

## リリースワークフローの実行方法

`.github/workflows/release-appstore.yml`（Actions 表示名: **Release (App Store & Homebrew)**）は以下の 3 通りの方法で実行できます。ビルド番号（`CFBundleVersion`）には GitHub Actions の `${{ github.run_number }}` が自動で設定されるため、同じバージョンで再実行しても単調増加が保証されます。

### 1. 手動実行（`workflow_dispatch`）— 初回検証・片方のみ公開・再アップロード向け

1. GitHub リポジトリの **Actions** タブ → **Release (App Store & Homebrew)** を開きます。
2. **Run workflow** をクリックします。
3. **`target`** と **`dry_run`** を選択して実行します。
   - **`target`**:
     - `both`（既定）: Mac App Store と Homebrew の両方を公開
     - `appstore`: Mac App Store のみ公開
     - `homebrew`: Homebrew（GitHub Release ZIP + `homebrew-tap` 更新）のみ公開（例: 既存タグ `v1.0.0` を Homebrew だけ公開したい場合）
   - **`dry_run`**:
     - `dry_run = true`: タグ作成と外部公開（App Store Connect アップロード / GitHub Release / Homebrew Tap 更新）をスキップし、テスト・Universal Binary ビルド・メタデータ／App Sandbox 検証のみを実行します（Secrets 未登録時の事前確認にも利用可能）。
     - `dry_run = false`: テスト通過後、未作成であれば `v<VERSION>` タグを作成し、選択した配信先へ公開します（既存タグがある場合はそのまま再利用します）。

### 2. `VERSION` ファイル更新（`main` への push）— 通常リリース向け

1. リポジトリルートの `VERSION` を新しいバージョン（例: `1.1.0`、必ず `X.Y.Z` 形式）へ更新して `main` ブランチへマージ／push します。
2. ワークフローが自動起動し、テスト通過後に `v1.1.0` タグを作成して **Mac App Store** と **Homebrew** の両方へ並列公開します。
   - ※同じバージョンのタグがすでに存在する場合は、誤った重複リリースを防ぐため自動実行を中断します。

### 3. `v*` タグの push

1. `VERSION` ファイルと同じバージョンのタグ（例: `v1.1.0`）を push すると自動起動し、Mac App Store と Homebrew の両方へ公開します。
2. タグ名（`v` 除去後）と `VERSION` ファイルの値が一致しない場合はエラーで停止します。

---

## トラブルシューティング

| 症状・エラー内容 | 原因と対処 |
| :--- | :--- |
| **Apple Developer 規約の同意エラー**（`Program License Agreement` 等） | [Apple Developer Account](https://developer.apple.com/account/) または App Store Connect にアクセスし、保留中の最新の契約・規約に同意してください。 |
| **権限不足エラー**（`Authentication failed` / `insufficient permissions` / 証明書作成不可） | 個人キーを使用しているか、チームキーのロールが不足しています。**チームキー** でロールが **Admin**（または **App Manager**）のキーを再確認・再発行してください。 |
| **アプリ未存在エラー**（`No suitable application records were found`） | Step 2 の App Store Connect アプリ作成が未完了、または Bundle ID（`com.sawarame.OCRft`）が一致していません。 |
| **バージョン形式エラー**（`VERSION の値が Mac App Store 向け形式 (X.Y.Z) ではありません`） | Mac App Store では `-beta.1` などのプレリリースサフィックス付きバージョンを受け付けません。`VERSION` は `0.1.0` のように数字とドットのみの `X.Y.Z` 形式で記載してください。 |
| **初回 Cloud Signing 時の証明書関連エラー** | チーム内で一度も Mac App Store 向け配布を行ったことがない場合、API Key のロールを **Admin** にするか、初回のみ Xcode から手動でアカウント連携・アーカイブを実行すると解消することがあります。 |
| **ビルド番号重複エラー**（`The bundle version must be higher than the previously uploaded version`） | ワークフローを削除して作り直した場合など、`github.run_number` が過去の最大ビルド番号を下回ると発生します。App Store Connect 側の現在の最大ビルド番号を確認し、新しいバージョンへ上げるかビルド番号にオフセットを加えて対応してください。 |
