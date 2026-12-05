#!/bin/zsh
# ログイン時に AIUsageBar.app を 1 回起動する LaunchAgent を入れる。入っていれば入れ替える。
# 使い方: scripts/install-launch-agent.sh [.app の場所]（既定は ~/Applications/AIUsageBar.app）
set -e
cd "${0:A:h}/.."
source scripts/config.sh
APP="${1:-${APP_DEST:-$APP_DEFAULT_DEST}}"
PLIST="$HOME/Library/LaunchAgents/$APP_ID.plist"
DOMAIN="gui/$(id -u)"

mkdir -p "${PLIST:h}"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<!-- $APP_NAME をログイン時に 1 回起動する。終了ボタンで止めたら次のログインまで起動しない -->
<plist version="1.0">
<dict>
	<key>Label</key><string>$APP_ID</string>
	<key>ProgramArguments</key>
	<array>
		<string>$APP/Contents/MacOS/$APP_NAME</string>
	</array>
	<key>RunAtLoad</key><true/>
	<key>LimitLoadToSessionType</key><string>Aqua</string>
	<key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
EOF
plutil -lint "$PLIST"

launchctl bootout "$DOMAIN/$APP_ID" 2>/dev/null || true
# bootout は終わりを待たずに返り、すぐ bootstrap すると Input/output error で失敗するので、消えるまで待つ
for _ in {1..50}; do launchctl print "$DOMAIN/$APP_ID" >/dev/null 2>&1 || break; sleep 0.1; done
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "installed: $PLIST"
