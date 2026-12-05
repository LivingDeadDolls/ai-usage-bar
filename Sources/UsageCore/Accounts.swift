// 設定フォルダの一覧（~/.config/usagebar/accounts.json）の読み書きと、全アカウントの取得・重複排除・並べ替え。
import Foundation

let home = FileManager.default.homeDirectoryForCurrentUser.path
let configFile = home + "/.config/usagebar/accounts.json"
public let defaultDir = ["claude": home + "/.claude", "codex": home + "/.codex"]
let envKey = ["claude": "CLAUDE_CONFIG_DIR", "codex": "CODEX_HOME"]

func loadSources() -> [String: [String]] {
    let saved = FileManager.default.contents(atPath: configFile).flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) }
    return (saved ?? ["claude": [defaultDir["claude"]!], "codex": [defaultDir["codex"]!]])
        .mapValues { $0.map { ($0 as NSString).expandingTildeInPath } }
}

public func discover(running: Running) -> [Account] {
    let fm = FileManager.default
    var sources = loadSources()
    var changed = !fm.fileExists(atPath: configFile)
    // ログイン情報のあるフォルダだけ足す（Claude は .claude.json、Codex は auth.json）
    for (provider, dirs) in running {
        for dir in dirs.keys.sorted() where !(sources[provider] ?? []).contains(dir)
            && fm.fileExists(atPath: dir + (provider == "claude" ? "/.claude.json" : "/auth.json")) {
            sources[provider, default: []].append(dir); changed = true
        }
    }
    if changed {
        try? fm.createDirectory(atPath: (configFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(sources).write(to: URL(fileURLWithPath: configFile), options: .atomic)
    }
    return ["codex", "claude"].flatMap { provider in
        (sources[provider] ?? []).map { dir in
            Account(id: dir, provider: provider, env: dir == defaultDir[provider] ? [:] : [envKey[provider]!: dir])
        }
    }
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
            do {
                result.usage = try account.provider == "claude" ? fetchClaude(env) : fetchCodex(env)
                result.error = nil
            } catch { result.usage = nil; result.error = error.localizedDescription }
            continuation.resume(returning: result)
        }
    }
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
