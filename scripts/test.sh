#!/bin/zsh
# swift test を流す。引数はそのまま swift test に渡す（例: scripts/test.sh --filter CollectTests）。
# Command Line Tools だけの環境では Testing.framework が標準の探索先に無く、素の swift test は no such module 'Testing' で落ちるので、
# その場合だけ場所を渡す。Xcode のある環境では付けない（Xcode 側の版と食い違う恐れがある）
set -e
cd "${0:A:h}/.."
flags=()
if [[ "$(xcode-select -p)" == */CommandLineTools ]]; then
    F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
    L=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
    flags=(-Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L)
fi
swift test "${flags[@]}" "$@"
