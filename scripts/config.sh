# build-app.sh と install-launch-agent.sh が読む設定。公開前に決め直す値はここだけ。
# バンドル ID（UserDefaults のドメインもこれになる）と LaunchAgent のラベル
APP_ID=io.github.livingdeaddolls.ai-usage-bar
# .app の名前と実行ファイル名
APP_NAME=AIUsageBar
# .app の出力先。環境変数 APP_DEST か、build-app.sh / install-launch-agent.sh の第 1 引数で変えられる
APP_DEFAULT_DEST="$HOME/Applications/$APP_NAME.app"
