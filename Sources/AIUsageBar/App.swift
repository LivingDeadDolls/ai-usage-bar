// アプリの入口。メニューバーのアイコン（MenuLabel を画像にしたもの）とパネルを置く。
import SwiftUI

@main struct UsageBarApp: App {
    @StateObject var store = Store()
    @State private var menuImages = MenuImageCache()
    @AppStorage("collapsed") var collapsed = ""   // パネルで隠したサービス（Panel と同じ保存値）

    init() {
        // 子プロセスが先に終わったあとに入力へ書くと SIGPIPE でアプリごと落ちるので、エラーとして受ける
        signal(SIGPIPE, SIG_IGN)
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(store: store)
        } label: {
            // メニューバーには図形がそのまま描かれないので、画像にしてから置く
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // パネルで隠したサービスは、ロゴだけ残してドーナツを出さない
            let hidden = collapsed.split(separator: ",")
            let cols = ["codex", "claude"].map { ($0, hidden.contains(Substring($0)) ? [] : store.column($0)) }
            let active = Set(store.accounts.filter { store.sessionCount($0) > 0 }.map(\.id))
            if let image = menuImages.image(cols: cols, active: active, dark: dark) {
                Image(nsImage: image)
            } else {
                Image(systemName: "gauge.with.dots.needle.33percent")
            }
        }
        .menuBarExtraStyle(.window)
    }
}
