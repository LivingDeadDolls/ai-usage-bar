// 設定フォルダの一覧（人が編集する accounts.json と、アプリ専用の discovered.json）の読み込みと、全アカウントの取得・重複排除・並べ替え。
import Foundation

let home = FileManager.default.homeDirectoryForCurrentUser.path
public let configFile = home + "/.config/usagebar/accounts.json"
public let discoveredFile = home + "/Library/Application Support/ai-usage-bar/discovered.json"
public let defaultDir = ["claude": home + "/.claude", "codex": home + "/.codex"]
let envKey = ["claude": "CLAUDE_CONFIG_DIR", "codex": "CODEX_HOME"]
// 取得用に起動した子の印。動いているセッションの数（Sessions.swift の countRunning）から外す
let probeKey = "AI_USAGE_BAR_PROBE"

// 設定ファイルの状態。無い／読めた／あるのに読めない（壊れている。上書きしない）。
// exclude は表示しないフォルダ（accounts.json の "exclude" 欄。サービスの一覧ではないので dirs には入れない）
enum SourcesFile {
    case missing
    case ok([String: [String]], exclude: [String])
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
        var dirs = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        let exclude = dirs.removeValue(forKey: "exclude") ?? []
        return .ok(dirs, exclude: exclude)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        return .missing
    } catch { return .broken(shortReason(error)) }
}

// フォルダの照合用の形（チルダ展開 → シンボリックリンクの解決 → 末尾の "/" を落とす）。別名のパスを同じフォルダとして比べるためで、
// CLI に渡す値と保存する値には使わない（元の文字列のまま）
func normalizePath(_ path: String) -> String {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath).resolvingSymlinksInPath().path
}

// 動いているセッションのフォルダのうち、一覧にも exclude（正規化済み）にも無くてログイン情報があるもの（Claude は .claude.json、Codex は auth.json）。
// 別名のパスが同時に動いていても 1 つだけ返す
private func newLoginDirs(_ running: Running, in sources: [String: [String]], excluding exclude: Set<String>) -> [String: [String]] {
    var result: [String: [String]] = [:]
    for (provider, dirs) in running {
        var known = exclude.union((sources[provider] ?? []).map(normalizePath))
        let added = dirs.keys.sorted().filter {
            !known.contains(normalizePath($0)) && FileManager.default.fileExists(atPath: $0 + (provider == "claude" ? "/.claude.json" : "/auth.json"))
                && known.insert(normalizePath($0)).inserted
        }
        if !added.isEmpty { result[provider] = added }
    }
    return result
}

// 読んだ結果を「フォルダの一覧」「表示しないフォルダ」「読めない理由」にする。無いときは空（既定値にするかは呼び出し側が決める）
private func unpack(_ state: SourcesFile, _ name: String) -> (dirs: [String: [String]], exclude: [String], error: String?) {
    switch state {
    case .ok(let dirs, let exclude): (dirs, exclude, nil)
    case .missing: ([:], [], nil)
    case .broken(let reason): ([:], [], "\(name) を読めない: \(reason)")
    }
}

// 動いているセッションから見つけたフォルダを discovered.json へ足す。discovered.json はアプリ専用で、人が編集する accounts.json には書かない
// （手編集と自動の書き込みが重なって失われないため）。exclude のフォルダは足さない。
// 排他ロックの中で読み直し、無いフォルダだけ足して atomic に書く。読んでから書くまでに別プロセスが書いた内容を失わないよう、判定をやり直す。
// 壊れている discovered.json は上書きしない。ロックを取れないときも、書き込みに失敗したときも、見つけたフォルダはメモリ上でだけ足す
private func updateDiscovered(_ file: String, known sources: [String: [String]], exclude: Set<String>, running: Running) -> (dirs: [String: [String]], error: String?) {
    func fresh(_ found: [String: [String]]) -> [String: [String]] {
        newLoginDirs(running, in: sources.merging(found) { $0 + $1 }, excluding: exclude)
    }
    func merged(_ dirs: [String: [String]]) -> [String: [String]] {
        dirs.merging(fresh(dirs)) { $0 + $1 }
    }
    let first = unpack(readSources(file), "discovered.json")
    if fresh(first.dirs).isEmpty { return (first.dirs, first.error) }
    try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    func unsaved(_ reason: String, from dirs: [String: [String]]) -> (dirs: [String: [String]], error: String?) {
        (merged(dirs), first.error ?? "discovered.json を保存できない: \(reason)")
    }
    let lock = open(file + ".lock", O_CREAT | O_RDWR, 0o600)
    guard lock >= 0 else { return unsaved("ロックファイルを開けない（\(String(cString: strerror(errno)))）", from: first.dirs) }
    defer { close(lock) }   // close でロックも外れる
    while flock(lock, LOCK_EX) != 0 {
        if errno != EINTR { return unsaved("ロックを取れない（\(String(cString: strerror(errno)))）", from: first.dirs) }
    }
    let (read, _, error) = unpack(readSources(file), "discovered.json")
    let dirs = merged(read)
    if dirs != read && error == nil {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do { try encoder.encode(dirs).write(to: URL(fileURLWithPath: file), options: .atomic) } catch {
            return unsaved(error.localizedDescription, from: read)
        }
    }
    return (dirs, error)
}

public struct Discovery: Sendable {
    public let accounts: [Account]
    public let configError: String?   // accounts.json / discovered.json が読めない・discovered.json を保存できないときの理由（どちらのファイルかを含む）
}

// 並びは accounts.json（無ければ既定値）、そのあとに discovered.json のうち accounts.json に無いフォルダ。accounts.json には書かない
public func discover(running: Running, file: String = configFile, discoveredFile: String = discoveredFile) -> Discovery {
    let state = readSources(file)
    var sources = defaultSources   // 無いときと壊れているときは既定値
    if case .ok(let saved, _) = state { sources = saved }
    let (_, excluded, configError) = unpack(state, "accounts.json")
    let exclude = Set(excluded.map(normalizePath))
    let discovered = updateDiscovered(discoveredFile, known: sources, exclude: exclude, running: running)
    let errors = [configError, discovered.error].compactMap { $0 }
    // 同じサービスの同じフォルダ（チルダ展開・リンク解決後）は 1 つにまとめ、exclude のフォルダは外す。Account.dir は元の文字列（チルダ展開のみ）
    let accounts = ["codex", "claude"].flatMap { provider in
        var seen = exclude
        return ((sources[provider] ?? []) + (discovered.dirs[provider] ?? [])).map { ($0 as NSString).expandingTildeInPath }.filter { seen.insert(normalizePath($0)).inserted }.map { dir in
            Account(provider: provider, dir: dir, env: dir == defaultDir[provider] ? [:] : [envKey[provider]!: dir])
        }
    }
    return Discovery(accounts: accounts, configError: errors.isEmpty ? nil : errors.joined(separator: " / "))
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
    public let all: [Account]         // 一覧の順に並べた、重複を除く前のもの。次回の previous に渡す
    public let accounts: [Account]    // all から同じアカウントを除いたもの
    public let listed: Int            // 重複を除く前の数
    public let configError: String?
}

// アプリ（Store.refresh）と SelfTest --live が通る収集処理: 一覧を決め、アカウントを 1 件ずつ順番に取得し、重複を除く。
// CLI 1 個で 90〜220MB のメモリを使うので、同時には起動しない。1 件取れるたびに onUpdate へ全体（重複を除く前）を渡す。
// previous は前回の all。まだ取っていないアカウントは前回の値のままで、失敗したアカウントも前回の値を残す（merge）ので、
// 途中でメールが消えて重複排除の結果が増減することがない。skipping のサービスは取得せず、前回の値をそのまま持つ
public func collect(running: Running, file: String = configFile, discoveredFile: String = discoveredFile, previous: [Account] = [],
                    skipping: Set<String> = [], onUpdate: (@MainActor @Sendable ([Account]) -> Void)? = nil) async -> Collected {
    let found = discover(running: running, file: file, discoveredFile: discoveredFile)
    var current = found.accounts.map { account in previous.first { $0.id == account.id } ?? account }
    for (index, account) in found.accounts.enumerated() where !skipping.contains(account.provider) {
        current[index] = merge(previous: previous, fetched: await fetch(account))
        if let onUpdate { let snapshot = current; await onUpdate(snapshot) }
    }
    return Collected(all: current, accounts: dedupe(current), listed: found.accounts.count, configError: found.configError)
}

// 取得の結果に前回の値を合わせる。成功なら新しい値と時刻。失敗で、前回の同じ id に値があれば、その値と時刻を残して新しい error を付ける
public func merge(previous: [Account], fetched: Account, now: Date = Date()) -> Account {
    var result = fetched
    if fetched.usage != nil { result.fetchedAt = now; return result }
    if let old = previous.first(where: { $0.id == fetched.id }), old.usage != nil {
        result.usage = old.usage; result.fetchedAt = old.fetchedAt
    }
    return result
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
