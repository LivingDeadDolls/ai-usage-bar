# AI-UsageBar (`ai-usage-bar`)

**AIエージェント** の使用制限枠（5時間枠・週枠・モデル別枠）を、複数アカウント分まとめて macOS のメニューバーで一覧監視できる常駐型ユーティリティアプリです。

アカウントごとに設定ディレクトリ（`CLAUDE_CONFIG_DIR` / `CODEX_HOME`）を分けて運用している環境でも、全アカウントの残りリソースを一目で把握できます。

---

## 主な特徴

- 🪟 **メニューバー常駐 & ドーナツ表示**
  - アカウントごとの使用率をドーナツゲージでコンパクトに可視化（緑 `< 50%` / 橙 `< 80%` / 赤 `≥ 80%`）。
  - メニューバーの背景色（明暗）に追従し、壁紙に応じた最適な視認性を自動確保。
  - セッション実行中のアカウントには右下に青いインジケータを表示。
- 📊 **詳細パネル**
  - 週枠、5時間枠、モデル別枠（Fable等）の残量および次回リセット日時を一覧表示。
  - 現在アクティブなセッション数のカウント（「使用中 N」表示）。
  - ドラッグ＆ドロップによるアカウントの並び替え（メニューバー側にも即時反映）。
  - サービス単位（Claude / Codex）の表示・非表示トグル機能。
- 💸 **トークン消費ゼロ**
  - 各 CLI の制御/読み取り専用インターフェースを利用するため、LLM モデルへのリクエストを行わず、API トークンを消費しません。
- ⚡️ **外部アプリ非依存・超軽量設計**
  - ログイン済みの `claude` / `codex` CLI があれば動作します。
  - CLI プロセスは 1 件ずつ逐次起動・監視し、メモリ消費の急増を防止。
  - プロセス監視は OS の内部 API を利用し、外部コマンドの fork/exec コストを最小限に抑制。
- 🛠 **Xcode 不要でビルド可能**
  - Swift Package Manager (SPM) 構成。Command Line Tools だけでビルド・インストールが完結します。

---

## 動作要件

- **OS**: macOS 14.0 (Sonoma) 以降
- **ツール**:
  - Swift Command Line Tools (SPM)
  - ログイン済みの [Claude Code](https://docs.anthropic.com/en/docs/agents-and-tools/claude-code/overview) (`claude` CLI)
  - ログイン済みの [Codex CLI](https://github.com/openai/codex) (`codex` CLI)

---

## インストール手順

リポジトリをクローン後、同梱のスクリプトを実行してください。

```bash
git clone https://github.com/LivingDeadDolls/ai-usage-bar.git
cd ai-usage-bar

# 1. アプリをビルドして ~/Applications に配置 (自己テストも実行されます)
./scripts/build-app.sh

# 2. ログイン時に自動起動する LaunchAgent を登録し、アプリを即時起動
./scripts/install-launch-agent.sh
```

> **Note**: アプリの終了ボタンで終了した場合、次回ログインまで再起動しません。手動で再度立ち上げたい場合は `open ~/Applications/AIUsageBar.app` を実行してください。

---

## アカウントの設定

### 設定ファイル: `~/.config/usagebar/accounts.json`

手動で管理したい設定ディレクトリを JSON 形式で定義します（ファイルが存在しない場合は、標準の `~/.claude` と `~/.codex` が読み込まれます）。

```json
{
  "claude": [
    "/Users/username/.claude",
    "/Users/username/claude-work"
  ],
  "codex": [
    "/Users/username/.codex"
  ],
  "exclude": [
    "/Users/username/old-profile"
  ]
}
```

- **自動検出**:
  実行中の `claude` / `codex` プロセスが `accounts.json` にないディレクトリを参照していた場合、認証情報が存在すれば自動で `~/Library/Application Support/ai-usage-bar/discovered.json` に追加・保持されます。
- **除外設定 (`exclude`)**:
  表示したくないディレクトリを指定できます。自動検出されたディレクトリや実行中セッションであっても、ここに記載されたパスは無視されます。
- **重複の排除**:
  同一ディレクトリ（シンボリックリンク含む）や同一アカウントの重複がある場合は、リストで前にある方が優先されます。

---

## パネルとメニューバーの操作

| 操作 | 動作 | 設定保存 |
| :--- | :--- | :---: |
| **メニューバーアイコン クリック** | 詳細パネルの表示 / 非表示 | — |
| **列見出しのアイコン クリック** | 対象サービス（Claude / Codex）の表示/非表示を切り替え。非表示時は更新取得も停止 | あり |
| **カードのドラッグ＆ドロップ** | 同一列内でアカウントの並び替え（メニューバーの並び順も連動） | あり |
| **「› 詳細」をクリック** | 5時間枠やモデル別制限枠（Claude）のアコーディオンを開閉 | あり |
| **更新ボタン (↻)** | 全アカウントの使用状況を即時再取得（非表示サービスを除く） | — |
| **終了ボタン (⏻)** | アプリを終了 | — |

---

## 既知の課題・注意事項

- **非公式インターフェースの利用**:
  本アプリは Claude Code の SDK 内部制御要求および Codex の実験的インターフェース（`app-server`）を利用しています。各 CLI のアップデートによって出力形式が変更された場合、一時的に取得エラーとなる可能性があります。
- **取得の失敗**:
  CLI の一時的な失敗（スリープ復帰直後の通信断など）では、カードは前回の値を表示したまま、メールアドレスの右に警告アイコンを出します。Claude の使用量 API は呼び出しが多いと 429 を返すことがあると報告されています（[anthropics/claude-code#31021](https://github.com/anthropics/claude-code/issues/31021)）。本アプリはアカウントごとに 5 分に 1 回（1 時間に 12 回）しか呼びませんが、長時間の連続稼働での挙動は未検証です。

---

## 開発

### プロジェクト構成

```
Package.swift
Sources/UsageCore/      UI を持たないロジック（CLI との通信、応答の解析、アカウント一覧、セッション検出）
Sources/AIUsageBar/     メニューバーとパネルの画面（SwiftUI）。Info.plist とロゴもここ
Tests/UsageCoreTests/   swift-testing のテスト
scripts/                .app の組み立て、テスト、LaunchAgent の登録（名前の設定は scripts/config.sh）
```

### テスト

```bash
swift test              # Xcode がある環境
./scripts/test.sh       # Command Line Tools だけの環境（Testing.framework の場所を補って swift test を流す）
```

手元のアカウントを実際に取得して結果を表示するテストは、環境変数を付けたときだけ動きます。

```bash
AI_USAGE_BAR_LIVE=1 ./scripts/test.sh --filter fetchAllAccounts
```

---

## アンインストール

```bash
launchctl bootout gui/$(id -u)/io.github.livingdeaddolls.ai-usage-bar
rm ~/Library/LaunchAgents/io.github.livingdeaddolls.ai-usage-bar.plist
rm -r ~/Applications/AIUsageBar.app
rm -r ~/Library/Application\ Support/ai-usage-bar ~/Library/Caches/ai-usage-bar
defaults delete io.github.livingdeaddolls.ai-usage-bar
```

`~/.config/usagebar/accounts.json` は手で作ったファイルなので、不要なら削除してください。

---

## ロゴについて

`Sources/AIUsageBar/Resources/` の `codex.svg` と `claude.svg` は OpenAI と Anthropic のロゴ（各社の商標）で、MIT ライセンスの対象外です。リポジトリを公開する場合は扱いを見直してください。ロゴは git の履歴にも含まれているため、ファイルを消すだけでなく、履歴から取り除く（`git filter-repo` など）か、ロゴを含まないリポジトリとして出し直す必要があります。
