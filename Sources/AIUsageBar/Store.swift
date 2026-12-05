// 画面が見る状態（アカウント・動いているセッション・並び順）と、定期更新のタイマー。
import AppKit
import UsageCore

@MainActor final class Store: ObservableObject {
    @Published var accounts: [Account]
    @Published var configError: String?   // accounts.json が読めないときの理由。パネルの見出しの下に出す
    @Published var sessions: [String: Int] = [:]   // 「provider:メール」→ 動いているセッションの数
    @Published var loading = false
    @Published var updated: Date?
    // ドラッグで決めた並び（アカウントの id の配列）。載っていないアカウントはメール順で後ろに付く
    @Published var order = UserDefaults.standard.stringArray(forKey: "order") ?? []
    private let emails = EmailCache()

    func sessionCount(_ account: Account) -> Int {
        account.usage?.accountEmail.map { sessions[account.provider + ":" + $0] ?? 0 } ?? 0
    }

    // 値が同じときは代入しない。@Published は代入のたびに画面（メニューバーの画像も）を描き直すため
    func updateSessions() {
        let latest = sessionsByEmail(runningDirs(), accounts: accounts, cache: emails)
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

    // 並び順と詳細の開閉は、以前はフォルダのパスで保存していた。アカウントの id へ一度だけ読み替える
    private func migrateStoredIDs() {
        let migrated = migrateIDs(order, accounts: accounts)
        if migrated != order { order = migrated; UserDefaults.standard.set(order, forKey: "order") }
        let expanded = (UserDefaults.standard.string(forKey: "expanded") ?? "").split(separator: "\n").map(String.init)
        let renamed = migrateIDs(expanded, accounts: accounts)
        if renamed != expanded { UserDefaults.standard.set(renamed.joined(separator: "\n"), forKey: "expanded") }
    }

    init() {
        let found = discover(running: [:])
        accounts = found.accounts; configError = found.configError
        migrateStoredIDs()
        Task { await refresh() }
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

    func refresh() async {
        guard !loading else { return }
        loading = true
        let collected = await collect(running: runningDirs())
        if collected.accounts != accounts { accounts = collected.accounts }
        if collected.configError != configError { configError = collected.configError }
        // 取得に数秒かかる間に 30 秒の判定やパネルの表示が新しい結果を入れているので、取得前の検出は使わず、もう一度検出する
        updateSessions()
        updated = Date(); loading = false
    }
}
