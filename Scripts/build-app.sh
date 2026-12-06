#!/bin/zsh
# AIUsageBar.app を組み立てて、テスト（Scripts/test.sh）を流す。作り直すときもこのスクリプトを流すだけでよい。
# 使い方: Scripts/build-app.sh [出力先の .app]（既定は ~/Applications/AIUsageBar.app。環境変数 APP_DEST でも指定できる）
set -e
# 相対パスは、リポジトリへ cd する前に、呼び出し元を基準に絶対パスへ直す
APP_ARG="${1:-$APP_DEST}"
[[ -n "$APP_ARG" ]] && APP_ARG="${APP_ARG:a}"
cd "${0:A:h}/.."
source Scripts/config.sh
APP="${APP_ARG:-$APP_DEFAULT_DEST}"

swift build -c release
BIN="$(swift build -c release --show-bin-path)"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Sources/AIUsageBar/Resources/* "$APP/Contents/Resources/"
# 動いている実行ファイルは上書きせず、置き換える（上書きすると署名が崩れて落ちることがある）
cp "$BIN/AIUsageBar" "$APP/Contents/MacOS/$APP_NAME.new"
mv -f "$APP/Contents/MacOS/$APP_NAME.new" "$APP/Contents/MacOS/$APP_NAME"
cp Sources/AIUsageBar/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $APP_ID" \
    -c "Set :CFBundleName $APP_NAME" -c "Set :CFBundleExecutable $APP_NAME" "$APP/Contents/Info.plist"
codesign -s - --force "$APP"

Scripts/test.sh
echo "built: $APP"
