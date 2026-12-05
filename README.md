# ai-usage-bar

Claude Code と Codex の使用上限（5 時間枠・週枠・モデル別の枠）を、複数のアカウントについてまとめて表示する macOS のメニューバー常駐アプリ。

- メニューバーには、サービスのロゴに続けて、アカウントごとの週の使用率をドーナツで並べる。今セッションが動いているアカウントには、ドーナツの右下に青い点が付く。
- メニューバーを押すと開くパネルには、アカウントごとのカードを Codex と Claude Code の 2 列で並べる。カードは週の使用率を標準で出し、5 時間枠とモデル別の枠は「詳細」の中にたたむ。
- カードはドラッグで並べ替えられる。列の見出しのアイコンを押すと、その列のカードとメニューバーのドーナツを隠せる。

## 必要なもの

- macOS 14 以降
- Swift 6 のツールチェーン（Command Line Tools で足りる。Xcode は要らない）
- `claude`（Claude Code）と `codex`（Codex CLI）。どちらもログイン済みで、`~/.local/bin`・`/opt/homebrew/bin`・`/usr/local/bin` のどれかにあること

## 入れ方

```sh
scripts/build-app.sh               # ~/Applications/AIUsageBar.app を作り、SelfTest を流す
scripts/install-launch-agent.sh    # ログイン時に起動する LaunchAgent を入れ、今すぐ起動する
```

作り直すときも同じ 2 つを流す。名前（バンドル ID・アプリ名・出力先）は `scripts/config.sh` にまとめてある。

外すときは、LaunchAgent を止めてから、アプリとアプリが作ったファイルを消す。

```sh
launchctl bootout gui/$(id -u)/io.github.livingdeaddolls.ai-usage-bar
rm ~/Library/LaunchAgents/io.github.livingdeaddolls.ai-usage-bar.plist
rm -r ~/Applications/AIUsageBar.app
rm -r ~/Library/Application\ Support/ai-usage-bar   # discovered.json とそのロック
rm -r ~/Library/Caches/ai-usage-bar                  # claude を起動するときの空の作業フォルダ
defaults delete io.github.livingdeaddolls.ai-usage-bar   # 保存した設定（並び順・隠したサービス・詳細の開閉）
```

`~/.config/usagebar/accounts.json` は人が書いたファイルなので、アプリは消さない。要らなければ自分で消す。

## アカウントの登録

表示するアカウントは、設定フォルダの一覧 `~/.config/usagebar/accounts.json` で決まる。Claude Code は `CLAUDE_CONFIG_DIR`、Codex は `CODEX_HOME` で切り替える設定フォルダを、1 つが 1 アカウントとして並べる。

```json
{
  "claude" : [ "/Users/me/.claude", "/Users/me/claude-work" ],
  "codex"  : [ "/Users/me/.codex" ]
}
```

`accounts.json` は人が編集するファイルで、アプリは書き込まない（作ることもしない）。無ければ、既定の `~/.claude` と `~/.codex` をメモリ上で使う。同じサービスに同じフォルダを 2 回書いたときは 1 つにまとめる。同じアカウントが 2 つのフォルダにあるときは、一覧で先に書かれたほうだけを表示する。

動いている `claude` や `codex` のセッションが一覧に無い設定フォルダを使っていれば、そのフォルダは別のファイル `~/Library/Application Support/ai-usage-bar/discovered.json` に自動で書き足す（ログイン情報のあるフォルダに限る。形は `accounts.json` と同じ）。書き足すときは `discovered.json.lock` で排他してから読み直す。表示は `accounts.json` の並びのあとに、`discovered.json` のうち `accounts.json` に無いフォルダを足したものになる。

`discovered.json` はアプリが管理するファイルなので、編集しない（手編集の保存が自動の書き込みと重なると、消した内容が戻ることがある）。自動で見つけたフォルダを表示から外したいときは、`accounts.json` の `exclude` に書く。`exclude` はサービスを問わず、フォルダのパス（`~` は展開する）で照合する。`exclude` に書いたフォルダは、`accounts.json` と `discovered.json` のどちらにあっても表示せず、`discovered.json` にも書き足さない。省略してよい。

```json
{
  "claude" : [ "/Users/me/.claude" ],
  "codex"  : [ "/Users/me/.codex" ],
  "exclude" : [ "/Users/me/claude-work" ]
}
```

どちらかのファイルがあるのに読めない（JSON が壊れている、型が違う）ときは、そのファイルを上書きしない。パネルの見出しの下に赤字で「accounts.json を読めない: 理由」または「discovered.json を読めない: 理由」を出す。`accounts.json` が読めないときは既定のフォルダを使い、`discovered.json` が読めないときはそれを無視する（動いているセッションのフォルダは、その回だけメモリ上で足す）。`discovered.json` のロックを取れないときも書き込まず、同じようにメモリ上で足して、「discovered.json を保存できない: 理由」を出す。

## 仕組み

値は 5 分ごとに、各設定フォルダで CLI を起動して聞く。どちらもモデルへの要求を送らないので、トークンは消費しない。CLI は専用のプロセスグループで起動し、聞き終えたらグループごと止めるので、CLI が起動した補助プロセスも残らない。

- **Claude Code**: `claude -p` を入出力とも stream-json で起動し、制御要求 `initialize`（メールとプラン）と `get_usage`（上限）を送る。利用者の SessionStart フックが 5 分ごとに動かないよう `disableAllHooks` を指定し、`--no-session-persistence` で会話の記録も残さない。
- **Codex**: `codex app-server` を起動し、JSON-RPC で `account/read` と `account/rateLimits/read` を呼ぶ。枠の種類は、返ってくる位置ではなく窓の長さ（300 分・10080 分・月単位）で見分ける。`rateLimitsByLimitId` に標準と別の枠があれば、「枠の名前・窓の長さ」のタイトルで詳細に足す。

- **取得は 1 件ずつ順番に行う。** CLI は 1 個で約 90〜220MB のメモリを使うので、全アカウントを同時に起動するとメモリが一時的に跳ね上がる。8 アカウントで全体は約 9 秒かかるが、1 件取れるたびにカードの値を差し替える。
- **失敗したときは前回の値を出し続ける。** スリープ復帰直後の通信断や 429 でも、カードの値とメニューバーのドーナツは消えない。カードのメールの右に警告のアイコンが付き、ポインタを乗せると前回の取得時刻と失敗の理由が出る。前回の値が無いときは、理由だけを赤字で出す。
- **隠したサービスは取得しない。** パネルの見出しで隠したサービスは、5 分ごとの更新でも CLI を起動しない（前回の値は持っておく）。表示に戻すと、前回の取得から 1 分以上たっていればすぐ 1 回取得する。

「使用中」の判定は 30 秒ごとに行う。外部コマンドは起動せず、`proc_listallpids` で `claude` と `codex` のプロセスを探し、その環境変数（`KERN_PROCARGS2`）から設定フォルダを読む。取得のために起動した子には `AI_USAGE_BAR_PROBE=1` を付け、数えない。カードへの割り当ては、まず同じサービスで設定フォルダが一致するカード（取得に失敗したカードも含む）、無ければ、ログイン情報（Claude は `.claude.json`、Codex は `auth.json`）に書かれたメールが一致するカードにする（重複排除で隠れたフォルダのセッションは、ここで表示中のカードに数える）。

どちらの取得方法も、安定版として公開された仕組みではない（Claude の `get_usage` は SDK の制御要求、Codex の app-server は実験的な機能）。CLI の更新で形が変わると、カードにエラーが出る。

上限を聞く回数は、アカウントごとに 5 分に 1 回（1 時間に 12 回）で、それぞれのアカウントのトークンで聞く。Claude の使用量の API は、呼び出しが多いと 429 を返し続けることがあると報告されている（[anthropics/claude-code#31021](https://github.com/anthropics/claude-code/issues/31021)）。この頻度で数時間以上動かしたときに 429 が出るかは確かめていない。出た場合も、カードは前回の値を出したまま、警告のアイコンで失敗を知らせる。

## 構成

```
Sources/UsageCore/    UI を持たないロジック（CLI との会話、応答の解析、アカウント一覧、セッションの検出）
Sources/AIUsageBar/   メニューバーとパネルの画面（SwiftUI）
Sources/SelfTest/     UsageCore の検査。build-app.sh が毎回流す（`swift run SelfTest` でも動く）
scripts/              .app の組み立てと LaunchAgent の登録
Resources/Info.plist  .app の Info.plist の元
```

Command Line Tools だけの環境では XCTest も swift-testing も使えないので、検査は実行ファイル（SelfTest）にしている。`swift run SelfTest --live` は、手元のアカウントについて実際に取得して結果を出す。

## ロゴについて

`Sources/AIUsageBar/Resources/` の `codex.svg` と `claude.svg` は、OpenAI と Anthropic のロゴ（各社の商標）である。このリポジトリを公開するときは、扱いを見直す必要がある。ロゴは最初のコミットから git の履歴に入っているので、公開するときはファイルを消すだけでは足りず、履歴からも取り除く（`git filter-repo` などで履歴を書き換える）か、ロゴを含まない新しいリポジトリとして出し直す。

## ライセンス

MIT（ロゴを除く）。[LICENSE](LICENSE) を参照。
