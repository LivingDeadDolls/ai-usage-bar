// 手元のアカウントを実際に取得して結果を標準出力に出す（動作確認用。検査はしない）。
// 環境変数 AI_USAGE_BAR_LIVE=1 のときだけ動く: AI_USAGE_BAR_LIVE=1 scripts/test.sh --filter LiveTests
import Foundation
import Testing
@testable import UsageCore

@Suite struct LiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AI_USAGE_BAR_LIVE"] == "1"))
    func fetchAllAccounts() async {
        signal(SIGPIPE, SIG_IGN)
        let running = runningDirs()
        print("running:", running.mapValues { $0.values.reduce(0, +) }, "dirs:", running.mapValues { $0.count })
        // アプリ（Store.refresh）と同じ収集処理と、取得後にもう一度検出したセッション数
        let collected = await collect(running: running)
        let accounts = collected.accounts
        let emails = EmailCache()
        let sessions = sessionsByAccount(runningDirs(), accounts: accounts) { emails.email(provider: $0, dir: $1) }
        if let error = collected.configError { print(error) }
        print("accounts: \(collected.listed) -> \(accounts.count) after dedupe, ok: \(accounts.filter { $0.usage != nil }.count)")
        for account in accounts {
            let used = account.usage?.main?.usedPercent.map { "\(Int($0))%" } ?? "-"
            let count = sessions[account.id] ?? 0
            print(account.provider, (account.dir as NSString).lastPathComponent == "home" ? String(account.dir.suffix(44).prefix(8)) : account.dir,
                  account.usage?.accountEmail ?? "?", account.usage?.loginMethod ?? "?", used, "sessions=\(count)", account.error ?? "")
        }
    }
}
