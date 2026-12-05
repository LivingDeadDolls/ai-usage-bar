// 設定フォルダの一覧（~/.config/usagebar/accounts.json）の読み書きと、全アカウントの取得・重複排除・並べ替え。
import Foundation

let home = FileManager.default.homeDirectoryForCurrentUser.path
public let configFile = home + "/.config/usagebar/accounts.json"
public let defaultDir = ["claude": home + "/.claude", "codex": home + "/.codex"]
let envKey = ["claude": "CLAUDE_CONFIG_DIR", "codex": "CODEX_HOME"]
// 取得用に起動した子の印。動いているセッションの数（Sessions.swift の countRunning）から外す
let probeKey = "AI_USAGE_BAR_PROBE"

// 設定ファイルの状態。無い（既定値で作ってよい）／読めた／あるのに読めない（壊れている。書き込まない）
enum SourcesFile {
    case missing
    case ok([String: [String]])
    case broken(String)
}

private let defaultSources = ["claude": [defaultDir["claude"]!], "codex": [defaultDir["codex"]!]]

// JSONDecoder のエラーを 1 行の説明にする
private func shortReason(_ error: Error) -> String {
    switch error {
    case DecodingError.dataCorrupted(let context), DecodingError.typeMismatch(_, let context),
         DecodingError.keyNotFound(_, let context), DecodingError.valueNotFound(_, let context):
        return context.debugDescription
    default: return error.localizedDescription
    }
}

func readSources(_ file: String) -> SourcesFile {
    do {
        return .ok(try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: URL(fileURLWithPath: file))))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        return .missing
    } catch { return .broken(shortReason(error)) }
}

// 動いているセッションのフォルダのうち、一覧に無くてログイン情報があるもの（Claude は .claude.json、Codex は auth.json）
private func newLoginDirs(_ running: Running, in sources: [String: [String]]) -> [String: [String]] {
    var result: [String: [String]] = [:]
    for (provider, dirs) in running {
        let known = (sources[provider] ?? []).map { ($0 as NSString).expandingTildeInPath }
        let added = dirs.keys.sorted().filter {
            !known.contains($0) && FileManager.default.fileExists(atPath: $0 + (provider == "claude" ? "/.claude.json" : "/auth.json"))
        }
        if !added.isEmpty { result[provider] = added }
    }
    return result
}

// accounts.json を排他ロックの中で読み直し、無いフォルダだけ足して atomic に書く。
// 読んでから書くまでに手編集や別プロセスが書いた内容を失わないよう、ロックの中で判定をやり直す
private func updateSources(_ file: String, running: Running) -> SourcesFile {
    try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    let lock = open(file + ".lock", O_CREAT | O_RDWR, 0o600)
    guard lock >= 0 else { return readSources(file) }
    defer { close(lock) }   // close でロックも外れる
    flock(lock, LOCK_EX)
    var sources: [String: [String]]
    var changed = false
    switch readSources(file) {
    case .broken(let reason): return .broken(reason)   // 壊れているファイルは上書きしない
    case .missing: sources = defaultSources; changed = true
    case .ok(let saved): sources = saved
    }
    for (provider, dirs) in newLoginDirs(running, in: sources) { sources[provider, default: []] += dirs; changed = true }
    if changed {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(sources).write(to: URL(fileURLWithPath: file), options: .atomic)
    }
    return .ok(sources)
}

public struct Discovery: Sendable {
    public let accounts: [Account]
    public let configError: String?   // accounts.json が読めないときの理由
}

public func discover(running: Running, file: String = configFile) -> Discovery {
    var state = readSources(file)
    switch state {
    case .ok(let sources) where newLoginDirs(running, in: sources).isEmpty: break
    case .broken: break
    default: state = updateSources(file, running: running)
    }
    var sources: [String: [String]]
    var configError: String?
    switch state {
    case .ok(let saved): sources = saved
    case .missing: sources = defaultSources   // 作れなかったとき
    case .broken(let reason):
        // 壊れていても動きは止めない。既定値と動いているセッションのフォルダを出し、ファイルには書かない
        configError = reason
        sources = defaultSources
        for (provider, dirs) in newLoginDirs(running, in: sources) { sources[provider, default: []] += dirs }
    }
    // 同じサービスの同じフォルダ（チルダ展開後）は 1 つにまとめる
    let accounts = ["codex", "claude"].flatMap { provider in
        var seen = Set<String>()
        return (sources[provider] ?? []).map { ($0 as NSString).expandingTildeInPath }.filter { seen.insert($0).inserted }.map { dir in
            Account(provider: provider, dir: dir, env: dir == defaultDir[provider] ? [:] : [envKey[provider]!: dir])
        }
    }
    return Discovery(accounts: accounts, configError: configError)
}

public func fetch(_ account: Account) async -> Account {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            var result = account
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = cliSearchPath
            // 既定のフォルダは環境変数なしで呼ぶ（CLAUDE_CONFIG_DIR を付けると Keychain の項目名が変わる）。
            // 親が Claude Code の中から起動された場合の API キーや入れ子の印も持ち込まない
            for key in env.keys where key.hasPrefix("ANTHROPIC_") || key.hasPrefix("CLAUDE_CODE") || key == "CLAUDECODE" { env[key] = nil }
            env["CLAUDE_CONFIG_DIR"] = nil; env["CODEX_HOME"] = nil
            env["DISABLE_AUTOUPDATER"] = "1"
            env.merge(account.env) { $1 }
            env[probeKey] = "1"
            do {
                result.usage = try account.provider == "claude" ? fetchClaude(env) : fetchCodex(env)
                result.error = nil
            } catch { result.usage = nil; result.error = error.localizedDescription }
            continuation.resume(returning: result)
        }
    }
}

public struct Collected: Sendable {
    public let accounts: [Account]    // 取得して、同じアカウントを除いたもの
    public let listed: Int            // 重複を除く前の数
    public let configError: String?
}

// アプリ（Store.refresh）と SelfTest --live が通る収集処理: 一覧を決め、全アカウントを並行して取得し、重複を除く
public func collect(running: Running, file: String = configFile) async -> Collected {
    let found = discover(running: running, file: file)
    let fetched = await withTaskGroup(of: Account.self) { group in
        for account in found.accounts { group.addTask { await fetch(account) } }
        var result: [String: Account] = [:]; for await account in group { result[account.id] = account }
        return result
    }
    return Collected(accounts: dedupe(found.accounts.compactMap { fetched[$0.id] }), listed: found.accounts.count, configError: found.configError)
}

// 同じアカウントが複数のフォルダにあるときは、一覧で先に書かれたほうだけ残す
public func dedupe(_ list: [Account]) -> [Account] {
    var seen = Set<String>()
    return list.filter { account in account.usage?.accountEmail.map { seen.insert(account.provider + ":" + $0).inserted } ?? true }
}

// target の位置へ id を差し込む。下へ動かすときは target の後ろに入る（ドロップ先のカードと入れ替わる見え方）
public func reorder(_ ids: [String], move id: String, before target: String) -> [String] {
    guard id != target, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return ids }
    var result = ids; result.remove(at: from); result.insert(id, at: to)
    return result
}

// 保存してある並び順・詳細の開閉は、以前はフォルダのパス（"/" で始まる）だった。そのパスを dir に持つアカウントの id へ読み替える。
// 該当するアカウントがまだ無い値は、そのまま残す（あとでそのフォルダが一覧に入ったときに読み替わる）
public func migrateIDs(_ saved: [String], accounts: [Account]) -> [String] {
    saved.flatMap { entry -> [String] in
        let matched = entry.hasPrefix("/") ? accounts.filter { $0.dir == entry }.map(\.id) : []
        return matched.isEmpty ? [entry] : matched
    }
}
