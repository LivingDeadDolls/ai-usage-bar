// UsageCore の検査。失敗したら行番号を出して終了コード 1 で落ちる（-O では precondition のメッセージが消えるので自前で出す）。
// --live を付けると、実際のアカウントを取得して動いているセッションの数まで表示する（動作確認用。検査には含めない）。
import Foundation
import UsageCore

func check(_ condition: @autoclosure () -> Bool, line: Int = #line) {
    if !condition() { print("selftest FAILED at SelfTest/main.swift:\(line)"); exit(1) }
}

func obj(_ text: String) -> JSON { try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! JSON }

func selfTest() {
    let iso = ISO8601DateFormatter()
    // Claude（claude -p の get_usage と initialize の account。実物を縮めたもの）
    let fable = parseClaude(
        account: obj(#"{"email":"a@example.com","subscriptionType":"Claude Team"}"#),
        usage: obj(#"{"subscription_type":"team","rate_limits":{"five_hour":{"utilization":63,"resets_at":"2026-12-05T16:40:00.307410+00:00"},"seven_day":{"utilization":30,"resets_at":"2026-12-07T12:00:00+00:00"},"model_scoped":[{"display_name":"Fable","utilization":26,"resets_at":"2026-12-07T12:00:00+00:00"}]}}"#))!
    check(fable.accountEmail == "a@example.com" && fable.loginMethod == "Team")
    check(fable.primary?.usedPercent == 63 && fable.primary?.windowMinutes == 300)
    check(abs(fable.primary!.resetsAt!.timeIntervalSince(iso.date(from: "2026-12-05T16:40:00Z")!) - 0.30741) < 0.001)
    check(fable.secondary?.resetsAt == iso.date(from: "2026-12-07T12:00:00Z"))   // 小数秒なしも読める
    // 標準は週、折りたたみは 5 時間とモデル別
    check(fable.main?.usedPercent == 30)
    check(fable.folded.map(\.title) == ["5時間", "Fable"] && fable.folded[1].window.usedPercent == 26)
    check(windowTitle(fable.primary!) == "5時間" && windowTitle(fable.secondary!) == "週")
    // Ultra は five_hour が null。account が取れなくても subscription_type でプランを出す
    let ultra = parseClaude(account: nil, usage: obj(#"{"subscription_type":"max","rate_limits":{"five_hour":null,"seven_day":{"utilization":2}}}"#))!
    check(ultra.primary == nil && ultra.main?.usedPercent == 2 && ultra.loginMethod == "max" && ultra.folded.isEmpty)
    check(parseClaude(account: nil, usage: obj(#"{"rate_limits_available":false}"#)) == nil)
    // Codex（app-server の実物の形）。週枠が primary に入って来るので、窓の長さで振り分ける
    let codex = parseCodex(
        account: obj(#"{"account":{"type":"chatgpt","email":"b@example.com","planType":"pro"}}"#),
        limits: obj(#"{"rateLimits":{"primary":{"usedPercent":100,"windowDurationMins":10080,"resetsAt":1797000000},"secondary":null},"planType":"pro"}"#))!
    check(codex.primary == nil && codex.secondary?.usedPercent == 100 && codex.accountEmail == "b@example.com")
    check(codex.secondary?.resetsAt == Date(timeIntervalSince1970: 1797000000) && codex.loginMethod == "pro")
    check(codex.main?.usedPercent == 100 && codex.folded.isEmpty)
    // 5 時間・週・月がそろう場合（月は折りたたみへ）
    let team = parseCodex(account: nil, limits: obj(#"{"rateLimits":{"primary":{"usedPercent":10,"windowDurationMins":300},"secondary":{"usedPercent":20,"windowDurationMins":43800}},"planType":"team"}"#))!
    check(team.primary?.usedPercent == 10 && team.secondary == nil && team.folded.map(\.title) == ["月"])
    // 週が無いときは 5 時間を標準に出し、折りたたみには入れない
    let onlyFive = Usage(primary: fable.primary, secondary: nil, accountEmail: nil, loginMethod: nil)
    check(onlyFive.main?.windowMinutes == 300 && onlyFive.folded.isEmpty)
    // 並べ替え: 上へ・下へ・自分自身・列にない id
    check(reorder(["a", "b", "c"], move: "c", before: "a") == ["c", "a", "b"])
    check(reorder(["a", "b", "c"], move: "a", before: "c") == ["b", "c", "a"])
    check(reorder(["a", "b", "c"], move: "b", before: "b") == ["a", "b", "c"])
    check(reorder(["a", "b", "c"], move: "x", before: "a") == ["a", "b", "c"])
    // 動いているプロセス: 空白を含むフォルダ、環境変数なし（既定のフォルダ）、パス付きの名前、対象外のプロセス
    let processes = [
        ProcInfo(exec: "/h/.local/bin/claude", argv: ["claude", "--resume", "X"], env: ["HOME=/h", "CLAUDE_CONFIG_DIR=/a b/home", "TERM=x"]),
        ProcInfo(exec: "/h/.local/bin/claude", argv: ["claude"], env: ["CLAUDE_CONFIG_DIR=/a b/home"]),
        ProcInfo(exec: "/opt/bin/codex", argv: ["/opt/bin/codex", "exec"], env: ["HOME=/h"]),
        ProcInfo(exec: "/usr/bin/node", argv: ["node"], env: ["CLAUDE_CONFIG_DIR=/zzz"]),
        ProcInfo(exec: "/usr/bin/true", argv: [], env: []),
    ]
    let running = countRunning(processes)
    check(running == ["claude": ["/a b/home": 2], "codex": [defaultDir["codex"]!: 1]])
    // KERN_PROCARGS2 のバイト列: argc、実行パス、詰め物の NUL、argv、環境変数
    func nul(_ strings: [String]) -> [UInt8] { strings.flatMap { Array($0.utf8) + [0] } }
    let raw = withUnsafeBytes(of: Int32(2)) { Array($0) } + nul(["/h/.local/bin/claude"]) + [0, 0, 0]
        + nul(["claude", "-p", "CODEX_HOME=/dec"]) + nul(["CLAUDE_CONFIG_DIR=/a b/home", "TERM=x"]) + [0, 0]
    let parsed = parseProcArgs(raw)
    check(parsed?.exec == "/h/.local/bin/claude" && parsed?.argv == ["claude", "-p"])
    check(parsed?.env == ["CODEX_HOME=/dec", "CLAUDE_CONFIG_DIR=/a b/home", "TERM=x"])
    check(parseProcArgs([1, 0]) == nil)
    // JWT の 2 番目の区切りに {"email":"a@example.com"}（base64url、パディングなし）
    check(jwtEmail("x.eyJlbWFpbCI6ImFAZXhhbXBsZS5jb20ifQ.y") == "a@example.com")
    check(jwtEmail("broken") == nil)
    // 同じメールは先のほうだけ残る。メールが取れていないものは残す
    let mk = { (id: String, email: String?) in
        Account(id: id, provider: "codex", env: [:], usage: email.map { Usage(primary: nil, secondary: nil, accountEmail: $0, loginMethod: nil) })
    }
    check(dedupe([mk("1", "a"), mk("2", "a"), mk("3", nil), mk("4", nil)]).map(\.id) == ["1", "3", "4"])
    // 取得済みのアカウントのフォルダはファイルを読まずにメールが引ける（存在しないフォルダでも数えられる）
    check(sessionsByEmail(["codex": ["1": 2, "2": 1, "/none": 1]], accounts: [mk("1", "a"), mk("2", "a")], cache: EmailCache()) == ["codex:a": 3])
    print("selftest ok")
}

func live() async {
    signal(SIGPIPE, SIG_IGN)
    let running = runningDirs()
    print("running:", running.mapValues { $0.values.reduce(0, +) }, "dirs:", running.mapValues { $0.count })
    let list = discover(running: running)
    let fetched = await withTaskGroup(of: Account.self) { group in
        for account in list { group.addTask { await fetch(account) } }
        var result: [String: Account] = [:]; for await account in group { result[account.id] = account }
        return result
    }
    let accounts = dedupe(list.compactMap { fetched[$0.id] })
    let sessions = sessionsByEmail(running, accounts: accounts, cache: EmailCache())
    print("accounts: \(list.count) -> \(accounts.count) after dedupe, ok: \(accounts.filter { $0.usage != nil }.count)")
    for account in accounts {
        let used = account.usage?.main?.usedPercent.map { "\(Int($0))%" } ?? "-"
        let count = account.usage?.accountEmail.map { sessions[account.provider + ":" + $0] ?? 0 } ?? 0
        print(account.provider, (account.id as NSString).lastPathComponent == "home" ? String(account.id.suffix(44).prefix(8)) : account.id,
              account.usage?.accountEmail ?? "?", account.usage?.loginMethod ?? "?", used, "sessions=\(count)", account.error ?? "")
    }
}

if CommandLine.arguments.contains("--live") {
    await live()
} else {
    selfTest()
}
