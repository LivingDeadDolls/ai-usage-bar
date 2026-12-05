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
    // 取得に失敗しても前回の値を残す: 成功は新しい値で error なし。失敗は、前回があれば前回の値と時刻に新しい error、無ければ値なしと error。
    // 前回に値が無い・別の id の前回は使わない。失敗が続いても、残すのは最後に成功した時刻
    let (earlier, later) = (Date(timeIntervalSince1970: 1_799_990_000), Date(timeIntervalSince1970: 1_800_000_000))
    let oldUsage = Usage(primary: nil, secondary: RateWindow(usedPercent: 10, resetsAt: nil, windowMinutes: 10080), accountEmail: "a", loginMethod: nil)
    let newUsage = Usage(primary: nil, secondary: RateWindow(usedPercent: 20, resetsAt: nil, windowMinutes: 10080), accountEmail: "a", loginMethod: nil)
    let kept = Account(provider: "codex", dir: "/1", env: [:], usage: oldUsage, error: "古い失敗", fetchedAt: earlier)
    let success = merge(previous: [kept], fetched: Account(provider: "codex", dir: "/1", env: [:], usage: newUsage), now: later)
    check(success.usage == newUsage && success.error == nil && success.fetchedAt == later)
    let failure = Account(provider: "codex", dir: "/1", env: [:], error: "通信できない")
    let held = merge(previous: [kept], fetched: failure, now: later)
    check(held.usage == oldUsage && held.error == "通信できない" && held.fetchedAt == earlier)
    check(merge(previous: [held], fetched: failure, now: later) == held)   // 失敗が続いても同じ
    let bare = merge(previous: [Account(provider: "codex", dir: "/1", env: [:], error: "x"), Account(provider: "claude", dir: "/1", env: [:], usage: oldUsage, fetchedAt: earlier)], fetched: failure, now: later)
    check(bare.usage == nil && bare.error == "通信できない" && bare.fetchedAt == nil)
    check(merge(previous: [], fetched: failure, now: later).usage == nil)
    // 残した値のメールで重複排除する（失敗した回にカードが増えない）
    check(dedupe([mk("1", "a"), held, mk("3", "b")]).map(\.dir) == ["1", "3"])
    // 動いているセッションの割り当て: 取得に失敗した（usage が nil の）アカウントでも dir が一致すれば数える。
    // dir が違ってもログイン情報のメールが一致すれば表示中のアカウントに数える（失敗したアカウントのメールは dir から読む）。どれにも当たらなければ数えない
    let failed = Account(provider: "codex", dir: "/1", env: [:])
    let mails = ["codex:/1": "q", "codex:/hidden": "a", "codex:/hidden2": "q", "codex:/other": "z"]
    let assigned = sessionsByAccount(
        ["codex": ["/1": 2, "/2": 1, "/hidden": 1, "/hidden2": 1, "/other": 1, "/none": 1], "claude": ["/1": 1]],
        accounts: [failed, mk("/2", "a")]) { mails[$0 + ":" + $1] }
    check(assigned == ["codex:/1": 3, "codex:/2": 2])
    // リンクと実体は同じフォルダ: どちらで動いていても同じアカウントに数える
    let realDir = NSTemporaryDirectory() + "usagebar-selftest-link-" + UUID().uuidString
    try! FileManager.default.createDirectory(atPath: realDir, withIntermediateDirectories: true)
    let linkDir = realDir + "-link"
    try! FileManager.default.createSymbolicLink(atPath: linkDir, withDestinationPath: realDir)
    check(sessionsByAccount(["codex": [linkDir: 1, realDir: 2]], accounts: [mk(realDir, "a")]) { _, _ in nil } == ["codex:" + realDir: 3])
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

// accounts.json（人が編集。アプリは書かない）と discovered.json（アプリ専用）の扱い。
// 本物の ~/.config/usagebar と ~/Library/Application Support/ai-usage-bar は触らず、一時フォルダのファイルを引数で渡す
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
    func bytes(_ file: String) -> Data { try! Data(contentsOf: URL(fileURLWithPath: file)) }
    func write(_ file: String, _ text: String) { try! Data(text.utf8).write(to: URL(fileURLWithPath: file)) }
    let home = fm.homeDirectoryForCurrentUser.path
    let claudeHome = defaultDir["claude"]!, codexHome = defaultDir["codex"]!
    let a = loginDir("a"), b = loginDir("b"), noLogin = loginDir("nologin", login: false)

    // どちらのファイルも無いとき: 既定値だけを使い、何も作らない（accounts.json も、フォルダも）。見つけたフォルダは discovered.json へ
    let config = base + "/new/accounts.json", found = base + "/app/discovered.json"
    let plain = discover(running: [:], file: config, discoveredFile: found)
    check(plain.configError == nil && plain.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome])
    check(!fm.fileExists(atPath: base + "/new") && !fm.fileExists(atPath: base + "/app"))
    let created = discover(running: ["claude": [a: 1, noLogin: 1]], file: config, discoveredFile: found)
    check(created.configError == nil && saved(found) == ["claude": [a]])
    check(!fm.fileExists(atPath: base + "/new") && !fm.fileExists(atPath: config + ".lock"))
    check(created.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome, "claude:" + a])
    check(created.accounts[2].env == ["CLAUDE_CONFIG_DIR": a] && created.accounts[1].env.isEmpty)

    // accounts.json があるとき: バイト単位で不変。手で書いたチルダと重複は 1 つにまとめ、別サービスなら別のアカウント。
    // 見つけたフォルダのうち accounts.json に無いものだけが discovered.json に入る
    let ok = base + "/ok.json", okFound = base + "/ok-discovered.json"
    write(ok, #"{"claude":["~/c1","~/c1","\#(a)"],"codex":["\#(a)"]}"#)
    let okBytes = bytes(ok)
    let merged = discover(running: ["claude": [a: 1, b: 1, noLogin: 1]], file: ok, discoveredFile: okFound)
    check(merged.configError == nil && saved(okFound) == ["claude": [b]] && bytes(ok) == okBytes)
    check(merged.accounts.map(\.id) == ["codex:" + a, "claude:" + home + "/c1", "claude:" + a, "claude:" + b])
    let foundBytes = bytes(okFound)
    _ = discover(running: ["claude": [a: 1, b: 1]], file: ok, discoveredFile: okFound)
    check(bytes(okFound) == foundBytes && bytes(ok) == okBytes)   // 足すものが無ければ書き直さない

    // 両方にあるフォルダは 1 つにまとまり、discovered.json の中の重複も 1 つ。並びは accounts.json が先
    write(okFound, #"{"claude":["\#(b)","\#(a)","\#(b)"]}"#)
    let both = discover(running: ["claude": [a: 1, b: 1]], file: ok, discoveredFile: okFound)
    check(both.accounts.map(\.id) == ["codex:" + a, "claude:" + home + "/c1", "claude:" + a, "claude:" + b])
    check(bytes(ok) == okBytes && saved(okFound) == ["claude": [b, a, b]])

    // accounts.json が壊れている・型が違うとき: 書かず、既定値で理由を返す。discovered.json は書いてよい
    for text in ["{oops", #"{"claude": "x"}"#, ""] {
        let broken = loginDir("broken").appending("/accounts.json"), brokenFound = broken + ".found"
        fm.createFile(atPath: broken, contents: Data(text.utf8))
        let result = discover(running: ["claude": [a: 1], "codex": [b: 1]], file: broken, discoveredFile: brokenFound)
        check(result.configError?.hasPrefix("accounts.json を読めない") == true && !(result.configError?.contains("discovered.json") ?? true))
        check(try! String(contentsOfFile: broken, encoding: .utf8) == text && !fm.fileExists(atPath: broken + ".lock"))
        check(saved(brokenFound) == ["claude": [a], "codex": [b]])
        check(result.accounts.map(\.id) == ["codex:" + codexHome, "codex:" + b, "claude:" + claudeHome, "claude:" + a])
    }

    // discovered.json が壊れているとき: 上書きせず無視し（見つけたフォルダはメモリ上でだけ足す）、どちらのファイルか分かる理由を返す
    for text in ["{oops", #"{"claude": "x"}"#, ""] {
        let brokenFound = loginDir("brokenfound").appending("/discovered.json")
        fm.createFile(atPath: brokenFound, contents: Data(text.utf8))
        let result = discover(running: ["claude": [a: 1]], file: ok, discoveredFile: brokenFound)
        check(result.configError?.hasPrefix("discovered.json を読めない") == true && !(result.configError?.contains("accounts.json") ?? true))
        check(try! String(contentsOfFile: brokenFound, encoding: .utf8) == text && bytes(ok) == okBytes)
        check(result.accounts.map(\.id) == ["codex:" + a, "claude:" + home + "/c1", "claude:" + a])
        let memoryOnly = discover(running: ["claude": [b: 1]], file: ok, discoveredFile: brokenFound)
        check(memoryOnly.accounts.last?.id == "claude:" + b && (try! String(contentsOfFile: brokenFound, encoding: .utf8)) == text)
    }

    let none = base + "/none.json"
    // exclude（accounts.json の表示しないフォルダ）: サービスを問わず、チルダ展開後のパスで照合する。
    // accounts.json にあっても discovered.json にあっても動いているセッションのフォルダでも出さず、discovered.json にも書かない
    let c = loginDir("c")
    let ex = base + "/ex.json", exFound = base + "/ex-discovered.json"
    write(ex, #"{"claude":["\#(a)","~/c1"],"codex":["\#(a)"],"exclude":["\#(b)","~/c1"]}"#)
    write(exFound, #"{"claude":["\#(b)","\#(a)"]}"#)
    let exBytes = bytes(ex), exFoundBytes = bytes(exFound)
    let hidden = discover(running: ["claude": [b: 1], "codex": [b: 1]], file: ex, discoveredFile: exFound)
    check(hidden.configError == nil && hidden.accounts.map(\.id) == ["codex:" + a, "claude:" + a])
    check(bytes(ex) == exBytes && bytes(exFound) == exFoundBytes)
    let exNew = base + "/ex-new.json"
    let onlyC = discover(running: ["claude": [b: 1, c: 1], "codex": [b: 1]], file: ex, discoveredFile: exNew)
    check(saved(exNew) == ["claude": [c]] && onlyC.accounts.map(\.id) == ["codex:" + a, "claude:" + a, "claude:" + c])   // exclude の b だけ書かれない
    let exOnly = base + "/ex-only-new.json"
    _ = discover(running: ["claude": [b: 1], "codex": [b: 1]], file: ex, discoveredFile: exOnly)
    check(!fm.fileExists(atPath: exOnly) && !fm.fileExists(atPath: exOnly + ".lock"))
    write(ex, #"{"claude":["\#(a)"],"codex":["\#(a)"],"exclude":["\#(a)"]}"#)   // 同じフォルダは両サービスとも消える
    check(discover(running: [:], file: ex, discoveredFile: exOnly).accounts.isEmpty)
    write(ex, #"{"claude":["\#(a)"],"exclude":"x"}"#)
    check(discover(running: [:], file: ex, discoveredFile: exOnly).configError?.hasPrefix("accounts.json を読めない") == true)

    // 別名のパス（シンボリックリンク）: 照合は正規化後の実体で行う。Account.dir と保存する値は元の文字列のまま
    let real = loginDir("real"), link = base + "/link"
    try! fm.createSymbolicLink(atPath: link, withDestinationPath: real)
    let aliasFound = base + "/alias-discovered.json"
    write(ex, #"{"claude":["\#(a)"],"exclude":["\#(real)/"]}"#)   // 末尾の "/" も同じ
    let viaLink = discover(running: ["claude": [link: 1]], file: ex, discoveredFile: aliasFound)
    check(viaLink.configError == nil && viaLink.accounts.map(\.id) == ["claude:" + a] && !fm.fileExists(atPath: aliasFound))
    write(ex, #"{"claude":["\#(a)"],"exclude":["\#(link)"]}"#)
    let viaReal = discover(running: ["claude": [real: 1]], file: ex, discoveredFile: aliasFound)
    check(viaReal.accounts.map(\.id) == ["claude:" + a] && !fm.fileExists(atPath: aliasFound))
    write(ex, #"{"claude":["\#(link)"]}"#)   // accounts.json にリンク側、動いているセッションに実体側: 1 つにまとまる
    let linkListed = discover(running: ["claude": [real: 1]], file: ex, discoveredFile: aliasFound)
    check(linkListed.accounts.map(\.id) == ["claude:" + link] && !fm.fileExists(atPath: aliasFound))
    write(ex, #"{"claude":["\#(link)","\#(real)"]}"#)
    check(discover(running: [:], file: ex, discoveredFile: aliasFound).accounts.map(\.id) == ["claude:" + link])
    let aliasPair = base + "/alias-pair.json"   // 別名が両方動いていても discovered.json には 1 つだけ
    let pair = discover(running: ["claude": [link: 1, real: 1]], file: none, discoveredFile: aliasPair)
    check(saved(aliasPair)["claude"]?.count == 1 && pair.accounts.count == 3)

    // ロックファイルを開けない（場所がディレクトリ）とき: discovered.json は作らない・変えない。見つけたフォルダはその回だけ返し、理由も返す
    let blockedFile = base + "/blocked.json"
    try! fm.createDirectory(atPath: blockedFile + ".lock", withIntermediateDirectories: true)
    let blocked = discover(running: ["claude": [a: 1]], file: none, discoveredFile: blockedFile)
    check(!fm.fileExists(atPath: blockedFile) && blocked.configError?.hasPrefix("discovered.json を保存できない") == true)
    check(blocked.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome, "claude:" + a])
    write(blockedFile, #"{"claude":["/m1"]}"#)
    let blockedBytes = bytes(blockedFile)
    let blocked2 = discover(running: ["claude": [a: 1]], file: none, discoveredFile: blockedFile)
    check(bytes(blockedFile) == blockedBytes && blocked2.configError?.hasPrefix("discovered.json を保存できない") == true)
    check(blocked2.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome, "claude:/m1", "claude:" + a])

    // ロックは取れたが書き込めない（置き場所のフォルダが書き込み不可）とき: 変えず、見つけたフォルダはその回だけ返し、理由も返す
    let readonly = base + "/readonly"
    try! fm.createDirectory(atPath: readonly, withIntermediateDirectories: true)
    fm.createFile(atPath: readonly + "/discovered.json.lock", contents: nil)   // ロックだけは取れるように先に作る
    try! fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readonly)
    let unwritable = discover(running: ["claude": [a: 1]], file: none, discoveredFile: readonly + "/discovered.json")
    try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readonly)
    check(!fm.fileExists(atPath: readonly + "/discovered.json") && unwritable.configError?.hasPrefix("discovered.json を保存できない: ") == true)
    check(unwritable.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome, "claude:" + a])

    // ロックの待ち中に別プロセスが書いても、読み直して残す
    let racy = base + "/racy.json"
    write(racy, #"{"claude":["/m1"]}"#)
    let lock = open(racy + ".lock", O_CREAT | O_RDWR, 0o600)
    flock(lock, LOCK_EX)
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { _ = discover(running: ["claude": [a: 1]], file: none, discoveredFile: racy); done.signal() }
    usleep(300_000)
    check(done.wait(timeout: .now()) == .timedOut)   // ロックが外れるまで書き込みに進まない
    write(racy, #"{"claude":["/m1","/m2"]}"#)
    close(lock)
    check(done.wait(timeout: .now() + 5) == .success && saved(racy) == ["claude": ["/m1", "/m2", a]])
    // 待っている間に壊されたら、読み直した結果が壊れているので書かない
    let lock2 = open(racy + ".lock", O_CREAT | O_RDWR, 0o600)
    flock(lock2, LOCK_EX)
    let done2 = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { _ = discover(running: ["claude": [b: 1]], file: none, discoveredFile: racy); done2.signal() }
    usleep(300_000)
    write(racy, "{oops")
    close(lock2)
    check(done2.wait(timeout: .now() + 5) == .success && (try! String(contentsOfFile: racy, encoding: .utf8)) == "{oops")
}

// LineClient: 普通の子とは話せて、SIGTERM を無視して黙る子（孫がパイプを握る）でも期限で read が nil、close が戻る。
// 直接の子は close で必ず回収され（ゾンビを残さない）、子孫はグループごと止まる
func selfTestLineClient() {
    let env = ["PATH": "/bin:/usr/bin"]
    let echo = try! LineClient("/bin/cat", [], env: env)
    try! echo.send(["id": 1])
    check((echo.read { ($0["id"] as? Int) == 1 })?["id"] as? Int == 1)
    let closing = Date(); echo.close()
    check(Date().timeIntervalSince(closing) < 2)
    func reaped(_ client: LineClient) -> Bool {
        var status: Int32 = 0
        return waitpid(client.pid, &status, WNOHANG) == -1 && errno == ECHILD   // 回収済みなら待つ子がもう無い
    }
    check(reaped(echo))

    let silent = try! LineClient("/bin/sh", ["-c", #"trap "" TERM; sleep 8"#], env: env, timeout: 0.5)
    let reading = Date()
    check(silent.read { _ in true } == nil)
    check(Date().timeIntervalSince(reading) < 2)
    let closingSilent = Date(); silent.close()
    check(Date().timeIntervalSince(closingSilent) < 4 && reaped(silent))

    // 子孫: SIGTERM を無視して黙る子が孫を起動していても、close のあとに孫が残らない（SIGTERM の無視は孫にも引き継がれるので SIGKILL まで届く）
    func grandchild(_ script: String, timeout: Double = 20) -> (client: LineClient, pid: pid_t) {
        let file = NSTemporaryDirectory() + "usagebar-selftest-pid-" + UUID().uuidString
        let client = try! LineClient("/bin/sh", ["-c", script, "sh", file], env: env, timeout: timeout)
        for _ in 0..<50 {
            if let text = try? String(contentsOfFile: file, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return (client, pid) }
            usleep(100_000)
        }
        check(false); fatalError()
    }
    func gone(_ pid: pid_t) -> Bool {
        for _ in 0..<20 { if kill(pid, 0) != 0 { return true }; usleep(50_000) }
        return false
    }
    let stubborn = grandchild(#"trap "" TERM; sleep 30 & echo $! > "$1"; sleep 30"#)
    check(kill(stubborn.pid, 0) == 0)
    stubborn.client.close()
    check(gone(stubborn.pid))
    // 直接の子が自分で終わる通常の場合も、グループに残った補助プロセスは止める（取得用の CLI が残すものは不要）
    let normal = grandchild(#"sleep 30 & echo $! > "$1"; cat"#)
    normal.client.close()
    check(gone(normal.pid) && reaped(normal.client))
    // 孫を起動して応答せずにすぐ終わる子: 親が 1 に付け替わった孫も、グループなので止まる（孫が出力を握っているので read は期限で nil）
    let early = grandchild(#"sleep 30 & echo $! > "$1"; exit 0"#, timeout: 0.5)
    check(early.client.read { _ in true } == nil)
    early.client.close()
    check(gone(early.pid) && reaped(early.client))
}

// collect を一時ファイルの accounts.json で通す。ログインしていない空のフォルダを Claude と Codex に 1 つずつ入れ、実際に CLI を起動する。
// 本物の ~/.config/usagebar と ~/Library/Application Support/ai-usage-bar は触らない。
// 確かめること: 1 件ずつ順番に onUpdate が呼ばれる、値が取れなければエラーの文言が付く、前回の値は失敗しても残る、skipping は取得しない
final class Updates: @unchecked Sendable { var sizes: [Int] = [] }

func selfTestCollect() async {
    let base = NSTemporaryDirectory() + "usagebar-selftest-collect-" + UUID().uuidString
    let claudeDir = base + "/claude", codexDir = base + "/codex"
    for dir in [claudeDir, codexDir] { try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
    let config = base + "/accounts.json", found = base + "/discovered.json"
    try! Data(#"{"claude":["\#(claudeDir)"],"codex":["\#(codexDir)"]}"#.utf8).write(to: URL(fileURLWithPath: config))
    let updates = Updates()
    let first = await collect(running: [:], file: config, discoveredFile: found) { updates.sizes.append($0.count) }
    check(first.listed == 2 && first.all.count == 2 && updates.sizes == [2, 2])   // 1 件ごとに全体（2 件）が渡る
    check(first.all.map(\.id) == ["codex:" + codexDir, "claude:" + claudeDir])
    for account in first.all { check(account.usage == nil && account.fetchedAt == nil && !(account.error ?? "").isEmpty) }
    // 前回に値があれば、失敗しても残る（error は今回の理由）。隠した（skipping の）サービスは取得せず、前回のまま
    let usage = Usage(primary: nil, secondary: RateWindow(usedPercent: 5, resetsAt: nil, windowMinutes: 10080), accountEmail: "z", loginMethod: nil)
    let stamp = Date(timeIntervalSince1970: 1_799_990_000)
    let previous = [Account(provider: "claude", dir: claudeDir, env: [:], usage: usage, fetchedAt: stamp),
                    Account(provider: "codex", dir: codexDir, env: [:], usage: usage, error: "前回の失敗", fetchedAt: stamp)]
    let second = await collect(running: [:], file: config, discoveredFile: found, previous: previous, skipping: ["codex"])
    check(second.all[1].usage == usage && !(second.all[1].error ?? "").isEmpty && second.all[1].fetchedAt == stamp)   // claude: 失敗しても前回の値
    check(second.all[0] == previous[1])   // codex: 取得せず、前回のまま
    check(second.accounts.count == 2)
}

func live() async {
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

if CommandLine.arguments.contains("--live") {
    await live()
} else {
    selfTest()
    await selfTestCollect()
    print("selftest collect ok")
}
