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
    // 標準以外の枠（rateLimitsByLimitId の別キー）は詳細へ。タイトルは limitName（無ければ limitId）・窓の長さ
    let standard = #""rateLimits":{"limitId":"codex","limitName":null,"primary":{"usedPercent":44,"windowDurationMins":10080,"resetsAt":1797066012},"secondary":null}"#
    let sameKeyOnly = parseCodex(account: nil, limits: obj("{" + standard + #","rateLimitsByLimitId":{"codex":{"limitId":"codex","limitName":null,"primary":{"usedPercent":44,"windowDurationMins":10080}}}}"#))!
    check(sameKeyOnly.secondary?.usedPercent == 44 && sameKeyOnly.folded.isEmpty)
    let withSpark = parseCodex(account: nil, limits: obj("{" + standard + #","rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":44,"windowDurationMins":10080}},"spark":{"limitId":"spark","limitName":"GPT-Spark","primary":{"usedPercent":5,"windowDurationMins":10080,"resetsAt":1797066012},"secondary":{"usedPercent":7,"windowDurationMins":300}},"other":{"limitId":"other","limitName":null,"primary":{"usedPercent":9,"windowDurationMins":300}}}}"#))!
    check(withSpark.secondary?.usedPercent == 44 && withSpark.folded.map(\.title) == ["other・5時間", "GPT-Spark・週", "GPT-Spark・5時間"])
    check(withSpark.folded[1].window.usedPercent == 5 && withSpark.folded[1].window.resetsAt == Date(timeIntervalSince1970: 1797066012))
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
        // 取得用に fetch が起動した子（印つき）は数えない
        ProcInfo(exec: "/h/.local/bin/claude", argv: ["claude", "-p"], env: ["CLAUDE_CONFIG_DIR=/a b/home", "AI_USAGE_BAR_PROBE=1"]),
        ProcInfo(exec: "/opt/bin/codex", argv: ["codex", "app-server"], env: ["AI_USAGE_BAR_PROBE=1"]),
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
    let mk = { (dir: String, email: String?) in
        Account(provider: "codex", dir: dir, env: [:], usage: email.map { Usage(primary: nil, secondary: nil, accountEmail: $0, loginMethod: nil) })
    }
    check(dedupe([mk("1", "a"), mk("2", "a"), mk("3", nil), mk("4", nil)]).map(\.dir) == ["1", "3", "4"])
    // 取得済みのアカウントのフォルダはファイルを読まずにメールが引ける（存在しないフォルダでも数えられる）
    check(sessionsByEmail(["codex": ["1": 2, "2": 1, "/none": 1]], accounts: [mk("1", "a"), mk("2", "a")], cache: EmailCache()) == ["codex:a": 3])
    // id は「サービス:フォルダ」。同じフォルダを両サービスに書いても別になる
    check(Account(provider: "claude", dir: "/x", env: [:]).id == "claude:/x" && Account(provider: "codex", dir: "/x", env: [:]).id == "codex:/x")
    // 保存済みの並び・開閉の読み替え: "/" で始まる古い形式だけ、そのパスを dir に持つ id へ（両サービスにあれば両方）。該当が無い値は残す
    let old = [Account(provider: "claude", dir: "/a", env: [:]), Account(provider: "codex", dir: "/a", env: [:]), Account(provider: "claude", dir: "/b", env: [:])]
    check(migrateIDs(["/b", "/a", "claude:/c", "/zz"], accounts: old) == ["claude:/b", "claude:/a", "codex:/a", "claude:/c", "/zz"])
    check(migrateIDs(migrateIDs(["/a"], accounts: old), accounts: old) == ["claude:/a", "codex:/a"])   // 読み替え済みは変わらない
    selfTestConfig()
    selfTestLineClient()
    print("selftest ok")
}

// accounts.json の扱い。本物の ~/.config/usagebar は触らず、一時フォルダのファイルを引数で渡す
func selfTestConfig() {
    let fm = FileManager.default
    let base = NSTemporaryDirectory() + "usagebar-selftest-" + UUID().uuidString
    // ログイン情報のあるフォルダ（Claude は .claude.json、Codex は auth.json）
    func loginDir(_ name: String, login: Bool = true) -> String {
        let dir = base + "/" + name
        try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if login { for file in [".claude.json", "auth.json"] { fm.createFile(atPath: dir + "/" + file, contents: Data("{}".utf8)) } }
        return dir
    }
    func saved(_ file: String) -> [String: [String]] { try! JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: URL(fileURLWithPath: file))) }
    let home = fm.homeDirectoryForCurrentUser.path
    let claudeHome = defaultDir["claude"]!, codexHome = defaultDir["codex"]!
    let a = loginDir("a"), b = loginDir("b")

    // 無いとき: 既定値＋動いているセッションのフォルダで作る（フォルダごと作る）
    let missing = base + "/new/accounts.json"
    let created = discover(running: ["claude": [a: 1]], file: missing)
    check(created.configError == nil && saved(missing) == ["claude": [claudeHome, a], "codex": [codexHome]])
    check(created.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome, "claude:" + a])
    check(created.accounts[2].env == ["CLAUDE_CONFIG_DIR": a] && created.accounts[1].env.isEmpty)

    // あるのに壊れている・型が違うとき: 書き込まず、既定値＋セッションのフォルダを出して、理由を返す
    for text in ["{oops", #"{"claude": "x"}"#, ""] {
        let broken = loginDir("broken").appending("/accounts.json")
        fm.createFile(atPath: broken, contents: Data(text.utf8))
        let result = discover(running: ["claude": [a: 1], "codex": [b: 1]], file: broken)
        check(result.configError?.isEmpty == false)
        check(try! String(contentsOfFile: broken, encoding: .utf8) == text && !fm.fileExists(atPath: broken + ".lock"))
        check(result.accounts.map(\.id) == ["codex:" + codexHome, "codex:" + b, "claude:" + claudeHome, "claude:" + a])
    }

    // 読めるとき: 無いフォルダだけ足し、手で書いたチルダは残す。同じサービスの同じパスは 1 つ、別サービスなら別のアカウント
    let ok = base + "/ok.json"
    try! Data(#"{"claude":["~/c1","~/c1","\#(a)"],"codex":["\#(a)"]}"#.utf8).write(to: URL(fileURLWithPath: ok))
    let noLogin = loginDir("nologin", login: false)
    let merged = discover(running: ["claude": [a: 1, b: 1, noLogin: 1]], file: ok)
    check(merged.configError == nil && saved(ok) == ["claude": ["~/c1", "~/c1", a, b], "codex": [a]])
    check(merged.accounts.map(\.id) == ["codex:" + a, "claude:" + home + "/c1", "claude:" + a, "claude:" + b])
    let before = try! Data(contentsOf: URL(fileURLWithPath: ok))
    _ = discover(running: ["claude": [a: 1, b: 1]], file: ok)
    check(try! Data(contentsOf: URL(fileURLWithPath: ok)) == before)   // 足すものが無ければ書き直さない

    // ロックの待ち中に手編集されても、読み直して残す
    let racy = base + "/racy.json"
    try! Data(#"{"claude":["/m1"]}"#.utf8).write(to: URL(fileURLWithPath: racy))
    let lock = open(racy + ".lock", O_CREAT | O_RDWR, 0o600)
    flock(lock, LOCK_EX)
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { _ = discover(running: ["claude": [a: 1]], file: racy); done.signal() }
    usleep(300_000)
    check(done.wait(timeout: .now()) == .timedOut)   // ロックが外れるまで書き込みに進まない
    try! Data(#"{"claude":["/m1","/m2"]}"#.utf8).write(to: URL(fileURLWithPath: racy))
    close(lock)
    check(done.wait(timeout: .now() + 5) == .success && saved(racy) == ["claude": ["/m1", "/m2", a]])
    // 待っている間に壊されたら、読み直した結果が壊れているので書かない
    let lock2 = open(racy + ".lock", O_CREAT | O_RDWR, 0o600)
    flock(lock2, LOCK_EX)
    let done2 = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { _ = discover(running: ["claude": [b: 1]], file: racy); done2.signal() }
    usleep(300_000)
    try! Data("{oops".utf8).write(to: URL(fileURLWithPath: racy))
    close(lock2)
    check(done2.wait(timeout: .now() + 5) == .success && (try! String(contentsOfFile: racy, encoding: .utf8)) == "{oops")
}

// LineClient: 普通の子とは話せて、SIGTERM を無視して黙る子（孫がパイプを握る）でも期限で read が nil、close が戻る
func selfTestLineClient() {
    let env = ["PATH": "/bin:/usr/bin"]
    let echo = try! LineClient("/bin/cat", [], env: env)
    try! echo.send(["id": 1])
    check((echo.read { ($0["id"] as? Int) == 1 })?["id"] as? Int == 1)
    let closing = Date(); echo.close()
    check(Date().timeIntervalSince(closing) < 2)

    let silent = try! LineClient("/bin/sh", ["-c", #"trap "" TERM; sleep 8"#], env: env, timeout: 0.5)
    let reading = Date()
    check(silent.read { _ in true } == nil)
    check(Date().timeIntervalSince(reading) < 2)
    let closingSilent = Date(); silent.close()
    check(Date().timeIntervalSince(closingSilent) < 4)
}

func live() async {
    signal(SIGPIPE, SIG_IGN)
    let running = runningDirs()
    print("running:", running.mapValues { $0.values.reduce(0, +) }, "dirs:", running.mapValues { $0.count })
    // アプリ（Store.refresh）と同じ収集処理と、取得後にもう一度検出したセッション数
    let collected = await collect(running: running)
    let accounts = collected.accounts
    let sessions = sessionsByEmail(runningDirs(), accounts: accounts, cache: EmailCache())
    if let error = collected.configError { print("accounts.json を読めない:", error) }
    print("accounts: \(collected.listed) -> \(accounts.count) after dedupe, ok: \(accounts.filter { $0.usage != nil }.count)")
    for account in accounts {
        let used = account.usage?.main?.usedPercent.map { "\(Int($0))%" } ?? "-"
        let count = account.usage?.accountEmail.map { sessions[account.provider + ":" + $0] ?? 0 } ?? 0
        print(account.provider, (account.dir as NSString).lastPathComponent == "home" ? String(account.dir.suffix(44).prefix(8)) : account.dir,
              account.usage?.accountEmail ?? "?", account.usage?.loginMethod ?? "?", used, "sessions=\(count)", account.error ?? "")
    }
}

if CommandLine.arguments.contains("--live") {
    await live()
} else {
    selfTest()
}
