// メニューバーに出す表示（ロゴ＋アカウントごとのドーナツ）と、それを画像にする処理。
import SwiftUI
import UsageCore

struct MenuLabel: View {
    let cols: [(String, [Account])]
    var active: Set<String> = []   // セッションが動いているアカウント（設定フォルダ）
    var body: some View {
        HStack(spacing: 3) {
            ForEach(cols, id: \.0) { provider, accounts in
                ProviderIcon(provider: provider, size: 15, mono: true)
                ForEach(accounts) { account in Donut(used: account.usage?.main?.usedPercent, active: active.contains(account.id)) }
                Spacer().frame(width: 5)
            }
        }
        .frame(height: 18)
    }
}

// 画像の描き直しが要るかどうかの比較に使う。見た目に効く入力だけを持つ
struct MenuImageKey: Equatable {
    let accounts: [Account]   // 並んで見えるもの。隠した列は空
    let active: Set<String>
    let dark: Bool
}

// 値が変わらない更新（時刻だけ変わるなど）で ImageRenderer を回さないよう、前回の画像を持っておく
@MainActor final class MenuImageCache {
    private var key: MenuImageKey?
    private var image: NSImage?

    func image(cols: [(String, [Account])], active: Set<String>, dark: Bool) -> NSImage? {
        let newKey = MenuImageKey(accounts: cols.flatMap(\.1), active: active, dark: dark)
        if newKey == key { return image }
        // 画像にすると周りの外観が伝わらないので、ダークかどうかを渡す（Codex のロゴの色が変わる）
        let renderer = ImageRenderer(content: MenuLabel(cols: cols, active: active).environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        image = renderer.nsImage
        key = image == nil ? nil : newKey   // 描けなかったときは次回も描き直す
        return image
    }
}
