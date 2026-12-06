// 画面が見る状態（アカウント・動いているセッション・並び順・隠したサービス・メニューバーの明暗）と、定期更新のタイマー。
import AppKit
import UsageCore

@MainActor final class Store: ObservableObject {
    @Published var accounts: [Account]   // 重複を除いたもの。画面はこれを見る
    @Published var configError: String?   // accounts.json / discovered.json が読めないときの理由。パネルの見出しの下に出す
    @Published var sessions: [String: Int] = [:]   // アカウントの id → 動いているセッションの数
    @Published var loading = false
    @Published var updated: Date?
    // ドラッグで決めた並び（アカウントの id の配列）。載っていないアカウントは、一覧の順で後ろに付く
    @Published var order = UserDefaults.standard.stringArray(forKey: "order") ?? []
    // パネルの見出しで隠したサービス。保存値は "claude,codex" の形。隠したサービスは取得しない
    @Published private(set) var collapsed = Set((UserDefaults.standard.string(forKey: "collapsed") ?? "").split(separator: ",").map(String.init))
    // メニューバーが暗いか。メニューバーの窓が見つかるまでは nil（そのときはアプリの外観で代用する）
    @Published private(set) var menuBarDark: Bool?
    private var all: [Account]   // 重複を除く前。次回の取得で前回の値として使う
    private var pending: Set<String> = []   // 取得中に表示へ戻されたサービス。終わったあとに取得する
    private var appearanceObserver: NSKeyValueObservation?
    private let emails = EmailCache()

    func sessionCount(_ account: Account) -> Int {
        sessions[account.id] ?? 0
    }

    // 値が同じときは代入しない。@Published は代入のたびに画面（メニューバーの画像も）を描き直すため
    func updateSessions() {
        let latest = sessionsByAccount(runningDirs(), accounts: accounts) { emails.email(provider: $0, dir: $1) }
        if latest != sessions { sessions = latest }
    }

    func column(_ provider: String) -> [Account] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return accounts.filter { $0.provider == provider }.sorted { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
    }

    func move(_ id: String, before target: String, in provider: String) {
        let ids = column(provider).map(\.id)
        order = reorder(ids, move: id, before: target) + order.filter { !ids.contains($0) }
        UserDefaults.standard.set(order, forKey: "order")
    }

    // 並び順と詳細の開閉は、以前はフォルダのパスで保存していた。アカウントの id へ読み替える。
    // 一覧にあとからフォルダが入ったときも読み替わるよう、起動時と accounts が変わるたびに呼ぶ（古い形式が残っていなければ書かない）
    private func migrateStoredIDs() {
        let migrated = migrateIDs(order, accounts: accounts)
        if migrated != order { order = migrated; UserDefaults.standard.set(order, forKey: "order") }
        let expanded = (UserDefaults.standard.string(forKey: "expanded") ?? "").split(separator: "\n").map(String.init)
        let renamed = migrateIDs(expanded, accounts: accounts)
        if renamed != expanded { UserDefaults.standard.set(renamed.joined(separator: "\n"), forKey: "expanded") }
    }

    init() {
        let found = discover(running: [:])
        accounts = found.accounts; all = found.accounts; configError = found.configError
        migrateStoredIDs()
        Task { await refresh() }
        Task { await watchMenuBarAppearance() }
        // 更新は急がないので、システムがほかの処理とまとめて起こせるよう tolerance を付ける
        let refreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in Task { @MainActor in await self.refresh() } }
        refreshTimer.tolerance = 30
        // 使用中の判定は軽いので、メニューバーの青い点が古くならないよう 30 秒ごとに読み直す
        let sessionTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in Task { @MainActor in self.updateSessions() } }
        sessionTimer.tolerance = 5
        // 復帰直後はネットワークがまだ繋がっていないことがあるので、少し待ってから更新する
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                await self.refresh()
            }
        }
    }

    // サービスを隠す・表示に戻す。表示に戻したサービスは、前回の取得から 1 分以上たっていればすぐ取得する
    func setCollapsed(_ provider: String, _ folded: Bool) {
        if folded { collapsed.insert(provider) } else { collapsed.remove(provider) }
        UserDefaults.standard.set(collapsed.sorted().joined(separator: ","), forKey: "collapsed")
        guard !folded, all.contains(where: { $0.provider == provider && Date().timeIntervalSince($0.fetchedAt ?? .distantPast) > 60 }) else { return }
        if loading { pending.insert(provider) } else { Task { await refresh(only: provider) } }
    }

    // only を渡すと、そのサービスだけ取得する。渡さなければ、隠していないサービスを全部取得する
    func refresh(only provider: String? = nil) async {
        guard !loading else { return }
        loading = true
        let skipping = provider.map { Set(["codex", "claude"]).subtracting([$0]) } ?? collapsed
        // 1 件取れるたびに画面の値を差し替える。数秒かかるので、全部終わるのを待たない
        let collected = await collect(running: runningDirs(), previous: all, skipping: skipping) { [weak self] in self?.apply($0) }
        apply(collected.all)
        if collected.configError != configError { configError = collected.configError }
        // 取得に数秒かかる間に 30 秒の判定やパネルの表示が新しい結果を入れているので、取得前の検出は使わず、もう一度検出する
        updateSessions()
        updated = Date(); loading = false
        if let next = pending.popFirst() { await refresh(only: next) }
    }

    // 取得の途中経過も、重複排除は前回の値を含む全体にかける（取得中のアカウントは前回のメールで判定され、カードが増減しない）
    private func apply(_ list: [Account]) {
        all = list
        let shown = dedupe(list)
        if shown != accounts { accounts = shown; migrateStoredIDs() }
    }

    // メニューバーの文字色はシステムの明暗ではなく壁紙などで決まる（ライトモードでも暗いことがある）ので、
    // アイコンが置かれた窓（NSStatusBarWindow。ディスプレイごとにあり、先頭を使う）の外観で決める。
    // 窓は起動直後には無いことがあるので見つかるまで探し、見つけたら外観の変化を 1 回だけ見張る
    private func watchMenuBarAppearance() async {
        for _ in 0..<20 {
            if let window = NSApp?.windows.first(where: { $0.className == "NSStatusBarWindow" }) {
                appearanceObserver = window.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] window, _ in
                    let dark = isDark(window.effectiveAppearance)
                    Task { @MainActor in if self?.menuBarDark != dark { self?.menuBarDark = dark } }
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}
