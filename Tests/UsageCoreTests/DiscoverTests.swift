// discover: accounts.json（人が編集。アプリは書かない）と discovered.json（アプリ専用）の扱い。
// 本物の ~/.config/usagebar と ~/Library/Application Support/ai-usage-bar は触らず、テストごとの一時フォルダのファイルを引数で渡す
import Foundation
import Testing
@testable import UsageCore

@Suite struct DiscoverTests {
    let fm = FileManager.default
    let claudeHome = defaultDir["claude"]!, codexHome = defaultDir["codex"]!

    // どちらのファイルも無いとき: 既定値だけを使い、何も作らない（accounts.json も、フォルダも）。見つけたフォルダは discovered.json へ
    @Test func noFilesUsesDefaultsAndWritesOnlyDiscovered() throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let a = try sandbox.loginDir("a"), noLogin = try sandbox.loginDir("nologin", login: false)
        let config = sandbox.base + "/new/accounts.json", found = sandbox.base + "/app/discovered.json"
        let plain = discover(running: [:], file: config, discoveredFile: found)
        #expect(plain.configError == nil && plain.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome])
        #expect(!fm.fileExists(atPath: sandbox.base + "/new") && !fm.fileExists(atPath: sandbox.base + "/app"))
        let created = discover(running: ["claude": [a: 1, noLogin: 1]], file: config, discoveredFile: found)
        #expect(created.configError == nil && sandbox.saved(found) == ["claude": [a]])
        #expect(!fm.fileExists(atPath: sandbox.base + "/new") && !fm.fileExists(atPath: config + ".lock"))
        #expect(created.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome, "claude:" + a])
        #expect(created.accounts[2].env == ["CLAUDE_CONFIG_DIR": a] && created.accounts[1].env.isEmpty)
    }

    // accounts.json があるとき: バイト単位で不変。手で書いたチルダと重複は 1 つにまとめ、別サービスなら別のアカウント。
    // 見つけたフォルダのうち accounts.json に無いものだけが discovered.json に入る
    @Test func accountsJsonIsNeverModified() throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let a = try sandbox.loginDir("a"), b = try sandbox.loginDir("b"), noLogin = try sandbox.loginDir("nologin", login: false)
        let ok = sandbox.base + "/ok.json", okFound = sandbox.base + "/ok-discovered.json"
        try sandbox.write(ok, #"{"claude":["~/c1","~/c1","\#(a)"],"codex":["\#(a)"]}"#)
        let okBytes = sandbox.bytes(ok)
        let merged = discover(running: ["claude": [a: 1, b: 1, noLogin: 1]], file: ok, discoveredFile: okFound)
        #expect(merged.configError == nil && sandbox.saved(okFound) == ["claude": [b]] && sandbox.bytes(ok) == okBytes)
        #expect(merged.accounts.map(\.id) == ["codex:" + a, "claude:" + home + "/c1", "claude:" + a, "claude:" + b])
        let foundBytes = sandbox.bytes(okFound)
        _ = discover(running: ["claude": [a: 1, b: 1]], file: ok, discoveredFile: okFound)
        #expect(sandbox.bytes(okFound) == foundBytes && sandbox.bytes(ok) == okBytes)   // 足すものが無ければ書き直さない

        // 両方にあるフォルダは 1 つにまとまり、discovered.json の中の重複も 1 つ。並びは accounts.json が先
        try sandbox.write(okFound, #"{"claude":["\#(b)","\#(a)","\#(b)"]}"#)
        let both = discover(running: ["claude": [a: 1, b: 1]], file: ok, discoveredFile: okFound)
        #expect(both.accounts.map(\.id) == ["codex:" + a, "claude:" + home + "/c1", "claude:" + a, "claude:" + b])
        #expect(sandbox.bytes(ok) == okBytes && sandbox.saved(okFound) == ["claude": [b, a, b]])
    }

    // accounts.json が壊れている・型が違うとき: 書かず、既定値で理由を返す。discovered.json は書いてよい
    @Test(arguments: ["{oops", #"{"claude": "x"}"#, ""])
    func brokenAccountsJsonIsKeptAndDefaultsUsed(text: String) throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let a = try sandbox.loginDir("a"), b = try sandbox.loginDir("b")
        let broken = try sandbox.loginDir("broken") + "/accounts.json", brokenFound = broken + ".found"
        fm.createFile(atPath: broken, contents: Data(text.utf8))
        let result = discover(running: ["claude": [a: 1], "codex": [b: 1]], file: broken, discoveredFile: brokenFound)
        #expect(result.configError?.hasPrefix("accounts.json を読めない") == true && !(result.configError?.contains("discovered.json") ?? true))
        #expect(sandbox.text(broken) == text && !fm.fileExists(atPath: broken + ".lock"))
        #expect(sandbox.saved(brokenFound) == ["claude": [a], "codex": [b]])
        #expect(result.accounts.map(\.id) == ["codex:" + codexHome, "codex:" + b, "claude:" + claudeHome, "claude:" + a])
    }

    // discovered.json が壊れているとき: 上書きせず無視し（見つけたフォルダはメモリ上でだけ足す）、どちらのファイルか分かる理由を返す
    @Test(arguments: ["{oops", #"{"claude": "x"}"#, ""])
    func brokenDiscoveredJsonIsKeptAndFoldersAddedInMemory(text: String) throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let a = try sandbox.loginDir("a"), b = try sandbox.loginDir("b")
        let ok = sandbox.base + "/ok.json"
        try sandbox.write(ok, #"{"claude":["~/c1","~/c1","\#(a)"],"codex":["\#(a)"]}"#)
        let okBytes = sandbox.bytes(ok)
        let brokenFound = try sandbox.loginDir("brokenfound") + "/discovered.json"
        fm.createFile(atPath: brokenFound, contents: Data(text.utf8))
        let result = discover(running: ["claude": [a: 1]], file: ok, discoveredFile: brokenFound)
        #expect(result.configError?.hasPrefix("discovered.json を読めない") == true && !(result.configError?.contains("accounts.json") ?? true))
        #expect(sandbox.text(brokenFound) == text && sandbox.bytes(ok) == okBytes)
        #expect(result.accounts.map(\.id) == ["codex:" + a, "claude:" + home + "/c1", "claude:" + a])
        let memoryOnly = discover(running: ["claude": [b: 1]], file: ok, discoveredFile: brokenFound)
        #expect(memoryOnly.accounts.last?.id == "claude:" + b && sandbox.text(brokenFound) == text)
    }

    // exclude（accounts.json の表示しないフォルダ）: サービスを問わず、チルダ展開後のパスで照合する。
    // accounts.json にあっても discovered.json にあっても動いているセッションのフォルダでも出さず、discovered.json にも書かない
    @Test func excludeHidesFoldersEverywhere() throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let a = try sandbox.loginDir("a"), b = try sandbox.loginDir("b"), c = try sandbox.loginDir("c")
        let ex = sandbox.base + "/ex.json", exFound = sandbox.base + "/ex-discovered.json"
        try sandbox.write(ex, #"{"claude":["\#(a)","~/c1"],"codex":["\#(a)"],"exclude":["\#(b)","~/c1"]}"#)
        try sandbox.write(exFound, #"{"claude":["\#(b)","\#(a)"]}"#)
        let exBytes = sandbox.bytes(ex), exFoundBytes = sandbox.bytes(exFound)
        let hidden = discover(running: ["claude": [b: 1], "codex": [b: 1]], file: ex, discoveredFile: exFound)
        #expect(hidden.configError == nil && hidden.accounts.map(\.id) == ["codex:" + a, "claude:" + a])
        #expect(sandbox.bytes(ex) == exBytes && sandbox.bytes(exFound) == exFoundBytes)
        let exNew = sandbox.base + "/ex-new.json"
        let onlyC = discover(running: ["claude": [b: 1, c: 1], "codex": [b: 1]], file: ex, discoveredFile: exNew)
        #expect(sandbox.saved(exNew) == ["claude": [c]] && onlyC.accounts.map(\.id) == ["codex:" + a, "claude:" + a, "claude:" + c])   // exclude の b だけ書かれない
        let exOnly = sandbox.base + "/ex-only-new.json"
        _ = discover(running: ["claude": [b: 1], "codex": [b: 1]], file: ex, discoveredFile: exOnly)
        #expect(!fm.fileExists(atPath: exOnly) && !fm.fileExists(atPath: exOnly + ".lock"))
        try sandbox.write(ex, #"{"claude":["\#(a)"],"codex":["\#(a)"],"exclude":["\#(a)"]}"#)   // 同じフォルダは両サービスとも消える
        #expect(discover(running: [:], file: ex, discoveredFile: exOnly).accounts.isEmpty)
        try sandbox.write(ex, #"{"claude":["\#(a)"],"exclude":"x"}"#)
        #expect(discover(running: [:], file: ex, discoveredFile: exOnly).configError?.hasPrefix("accounts.json を読めない") == true)
    }

    // 別名のパス（シンボリックリンク）: 照合は正規化後の実体で行う。Account.dir と保存する値は元の文字列のまま
    @Test func aliasPathsAreComparedByRealPath() throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let a = try sandbox.loginDir("a"), real = try sandbox.loginDir("real"), link = sandbox.base + "/link"
        try fm.createSymbolicLink(atPath: link, withDestinationPath: real)
        let ex = sandbox.base + "/ex.json", aliasFound = sandbox.base + "/alias-discovered.json"
        try sandbox.write(ex, #"{"claude":["\#(a)"],"exclude":["\#(real)/"]}"#)   // 末尾の "/" も同じ
        let viaLink = discover(running: ["claude": [link: 1]], file: ex, discoveredFile: aliasFound)
        #expect(viaLink.configError == nil && viaLink.accounts.map(\.id) == ["claude:" + a] && !fm.fileExists(atPath: aliasFound))
        try sandbox.write(ex, #"{"claude":["\#(a)"],"exclude":["\#(link)"]}"#)
        let viaReal = discover(running: ["claude": [real: 1]], file: ex, discoveredFile: aliasFound)
        #expect(viaReal.accounts.map(\.id) == ["claude:" + a] && !fm.fileExists(atPath: aliasFound))
        try sandbox.write(ex, #"{"claude":["\#(link)"]}"#)   // accounts.json にリンク側、動いているセッションに実体側: 1 つにまとまる
        let linkListed = discover(running: ["claude": [real: 1]], file: ex, discoveredFile: aliasFound)
        #expect(linkListed.accounts.map(\.id) == ["claude:" + link] && !fm.fileExists(atPath: aliasFound))
        try sandbox.write(ex, #"{"claude":["\#(link)","\#(real)"]}"#)
        #expect(discover(running: [:], file: ex, discoveredFile: aliasFound).accounts.map(\.id) == ["claude:" + link])
        let aliasPair = sandbox.base + "/alias-pair.json"   // 別名が両方動いていても discovered.json には 1 つだけ
        let pair = discover(running: ["claude": [link: 1, real: 1]], file: sandbox.base + "/none.json", discoveredFile: aliasPair)
        #expect(sandbox.saved(aliasPair)?["claude"]?.count == 1 && pair.accounts.count == 3)
    }

    // ロックファイルを開けない（場所がディレクトリ）とき: discovered.json は作らない・変えない。見つけたフォルダはその回だけ返し、理由も返す
    @Test func unopenableLockFileLeavesDiscoveredUntouched() throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let a = try sandbox.loginDir("a")
        let none = sandbox.base + "/none.json", blockedFile = sandbox.base + "/blocked.json"
        try fm.createDirectory(atPath: blockedFile + ".lock", withIntermediateDirectories: true)
        let blocked = discover(running: ["claude": [a: 1]], file: none, discoveredFile: blockedFile)
        #expect(!fm.fileExists(atPath: blockedFile) && blocked.configError?.hasPrefix("discovered.json を保存できない") == true)
        #expect(blocked.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome, "claude:" + a])
        try sandbox.write(blockedFile, #"{"claude":["/m1"]}"#)
        let blockedBytes = sandbox.bytes(blockedFile)
        let blocked2 = discover(running: ["claude": [a: 1]], file: none, discoveredFile: blockedFile)
        #expect(sandbox.bytes(blockedFile) == blockedBytes && blocked2.configError?.hasPrefix("discovered.json を保存できない") == true)
        #expect(blocked2.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome, "claude:/m1", "claude:" + a])
    }

    // ロックは取れたが書き込めない（置き場所のフォルダが書き込み不可）とき: 変えず、見つけたフォルダはその回だけ返し、理由も返す
    @Test func unwritableFolderLeavesDiscoveredUntouched() throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let a = try sandbox.loginDir("a")
        let readonly = sandbox.base + "/readonly"
        try fm.createDirectory(atPath: readonly, withIntermediateDirectories: true)
        fm.createFile(atPath: readonly + "/discovered.json.lock", contents: nil)   // ロックだけは取れるように先に作る
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readonly)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readonly) }   // sandbox.remove の前に戻す
        let unwritable = discover(running: ["claude": [a: 1]], file: sandbox.base + "/none.json", discoveredFile: readonly + "/discovered.json")
        #expect(!fm.fileExists(atPath: readonly + "/discovered.json") && unwritable.configError?.hasPrefix("discovered.json を保存できない: ") == true)
        #expect(unwritable.accounts.map(\.id) == ["codex:" + codexHome, "claude:" + claudeHome, "claude:" + a])
    }

    // ロックの待ち中に別プロセスが書いても、読み直して残す
    @Test func writesDuringLockWaitAreKept() throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let a = try sandbox.loginDir("a"), b = try sandbox.loginDir("b")
        let none = sandbox.base + "/none.json", racy = sandbox.base + "/racy.json"
        try sandbox.write(racy, #"{"claude":["/m1"]}"#)
        let lock = open(racy + ".lock", O_CREAT | O_RDWR, 0o600)
        flock(lock, LOCK_EX)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { _ = discover(running: ["claude": [a: 1]], file: none, discoveredFile: racy); done.signal() }
        usleep(300_000)
        #expect(done.wait(timeout: .now()) == .timedOut)   // ロックが外れるまで書き込みに進まない
        try sandbox.write(racy, #"{"claude":["/m1","/m2"]}"#)
        close(lock)
        #expect(done.wait(timeout: .now() + 5) == .success && sandbox.saved(racy) == ["claude": ["/m1", "/m2", a]])
        // 待っている間に壊されたら、読み直した結果が壊れているので書かない
        let lock2 = open(racy + ".lock", O_CREAT | O_RDWR, 0o600)
        flock(lock2, LOCK_EX)
        let done2 = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { _ = discover(running: ["claude": [b: 1]], file: none, discoveredFile: racy); done2.signal() }
        usleep(300_000)
        try sandbox.write(racy, "{oops")
        close(lock2)
        #expect(done2.wait(timeout: .now() + 5) == .success && sandbox.text(racy) == "{oops")
    }
}
