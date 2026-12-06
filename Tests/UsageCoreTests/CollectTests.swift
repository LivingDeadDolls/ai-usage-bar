// collect を一時ファイルの accounts.json で通す。ログインしていない空のフォルダを Claude と Codex に 1 つずつ入れ、実際に CLI を起動する。
// 本物の ~/.config/usagebar と ~/Library/Application Support/ai-usage-bar は触らない。
// 確かめること: 1 件ずつ順番に onUpdate が呼ばれる、値が取れなければエラーの文言が付く、前回の値は失敗しても残る、skipping は取得しない
import Foundation
import Testing
@testable import UsageCore

final class Updates: @unchecked Sendable { var sizes: [Int] = [] }

@Suite struct CollectTests {
    @Test func collectFetchesOneByOneAndKeepsPreviousOnFailure() async throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let claudeDir = try sandbox.loginDir("claude", login: false), codexDir = try sandbox.loginDir("codex", login: false)
        let config = sandbox.base + "/accounts.json", found = sandbox.base + "/discovered.json"
        try sandbox.write(config, #"{"claude":["\#(claudeDir)"],"codex":["\#(codexDir)"]}"#)
        let updates = Updates()
        let first = await collect(running: [:], file: config, discoveredFile: found) { updates.sizes.append($0.count) }
        #expect(first.listed == 2 && first.all.count == 2 && updates.sizes == [2, 2])   // 1 件ごとに全体（2 件）が渡る
        #expect(first.all.map(\.id) == ["codex:" + codexDir, "claude:" + claudeDir])
        for account in first.all { #expect(account.usage == nil && account.fetchedAt == nil && !(account.error ?? "").isEmpty) }
        // 前回に値があれば、失敗しても残る（error は今回の理由）。隠した（skipping の）サービスは取得せず、前回のまま
        let usage = Usage(primary: nil, secondary: RateWindow(usedPercent: 5, resetsAt: nil, windowMinutes: 10080), accountEmail: "z", loginMethod: nil)
        let stamp = Date(timeIntervalSince1970: 1_799_990_000)
        let previous = [Account(provider: "claude", dir: claudeDir, env: [:], usage: usage, fetchedAt: stamp),
                        Account(provider: "codex", dir: codexDir, env: [:], usage: usage, error: "前回の失敗", fetchedAt: stamp)]
        let second = await collect(running: [:], file: config, discoveredFile: found, previous: previous, skipping: ["codex"])
        #expect(second.all[1].usage == usage && !(second.all[1].error ?? "").isEmpty && second.all[1].fetchedAt == stamp)   // claude: 失敗しても前回の値
        #expect(second.all[0] == previous[1])   // codex: 取得せず、前回のまま
        #expect(second.accounts.count == 2)
    }
}
