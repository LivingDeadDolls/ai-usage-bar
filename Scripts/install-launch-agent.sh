#!/bin/zsh
# ログイン時に AIUsageBar.app を 1 回起動する LaunchAgent を入れる。入っていれば入れ替える。
# 使い方: Scripts/install-launch-agent.sh [.app の場所]（既定は ~/Applications/AIUsageBar.app）
set -e
# 相対パスは、リポジトリへ cd する前に、呼び出し元を基準に絶対パスへ直す
APP_ARG="${1:-$APP_DEST}"
[[ -n "$APP_ARG" ]] && APP_ARG="${APP_ARG:a}"
cd "${0:A:h}/.."
source Scripts/config.sh
APP="${APP_ARG:-$APP_DEFAULT_DEST}"
PLIST="$HOME/Library/LaunchAgents/$APP_ID.plist"
DOMAIN="gui/$(id -u)"

mkdir -p "${PLIST:h}"
# plist は plutil で値を 1 つずつ入れる（文字列に埋め込むと、& や < を含むパスで XML が壊れる）。
# $APP_NAME をログイン時に 1 回起動する。終了ボタンで止めたら次のログインまで起動しない。
# 既にある plist は -create で作り直される
plutil -create xml1 "$PLIST"
plutil -insert Label -string "$APP_ID" "$PLIST"
plutil -insert ProgramArguments -array "$PLIST"
plutil -insert ProgramArguments.0 -string "$APP/Contents/MacOS/$APP_NAME" "$PLIST"
plutil -insert RunAtLoad -bool YES "$PLIST"
plutil -insert LimitLoadToSessionType -string Aqua "$PLIST"
plutil -insert ProcessType -string Interactive "$PLIST"
plutil -lint "$PLIST"

launchctl bootout "$DOMAIN/$APP_ID" 2>/dev/null || true
# bootout は終わりを待たずに返り、すぐ bootstrap すると Input/output error で失敗するので、消えるまで待つ
for _ in {1..50}; do launchctl print "$DOMAIN/$APP_ID" >/dev/null 2>&1 || break; sleep 0.1; done
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "installed: $PLIST"
