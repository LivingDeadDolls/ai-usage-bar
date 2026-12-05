// 動いている claude / codex のセッションの検出（外部コマンドなしで libproc と sysctl を使う）と、使うアカウントのメールの特定。
import Darwin
import Foundation

// provider → (設定フォルダ → 動いているセッションの数)。環境変数が無ければ既定のフォルダ
public typealias Running = [String: [String: Int]]

public struct ProcInfo {
    public let exec: String       // KERN_PROCARGS2 の実行パス（起動時に指定された、シンボリックリンクのままのパス）
    public let argv: [String]
    public let env: [String]      // "NAME=値" の形
    public init(exec: String, argv: [String], env: [String]) { self.exec = exec; self.argv = argv; self.env = env }
}

// KERN_PROCARGS2 の中身: Int32 の argc、実行パス、詰め物の NUL、argv を argc 個、環境変数（空文字列で終わる）
public func parseProcArgs(_ bytes: [UInt8]) -> ProcInfo? {
    guard bytes.count > 4 else { return nil }
    let argc = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
    var index = 4
    func nextString() -> String {
        let start = index
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        defer { index += 1 }
        return String(decoding: bytes[start..<min(index, bytes.count)], as: UTF8.self)
    }
    let exec = nextString()
    while index < bytes.count, bytes[index] == 0 { index += 1 }
    let argv = (0..<max(0, min(argc, bytes.count))).map { _ in nextString() }
    var env: [String] = []
    while index < bytes.count { let entry = nextString(); if entry.isEmpty { break }; env.append(entry) }
    return ProcInfo(exec: exec, argv: argv, env: env)
}

// argv[0]（無ければ実行パス）の末尾が claude / codex のプロセスだけ数える
public func countRunning(_ processes: [ProcInfo]) -> Running {
    var result: Running = [:]
    for process in processes {
        // 取得用に fetch が起動した子は、使用中に数えない
        if process.env.contains(where: { $0.hasPrefix(probeKey + "=") }) { continue }
        let names = [process.argv.first, process.exec].compactMap { $0.map { ($0 as NSString).lastPathComponent } }
        guard let provider = names.first(where: { envKey[$0] != nil }), let key = envKey[provider] else { continue }
        let dir = process.env.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
        result[provider, default: [:]][dir.flatMap { $0.isEmpty ? nil : $0 } ?? defaultDir[provider]!, default: 0] += 1
    }
    return result
}

private func readProcArgs(_ pid: pid_t) -> ProcInfo? {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
    return parseProcArgs(Array(buffer.prefix(size)))
}

// proc_name が claude / codex で始まるものだけ引数を読む。ただし Claude Code は実体のファイル名がバージョン番号
// （例 2.1.337。~/.local/bin/claude はそこへのリンク）で proc_name もそうなるため、数字で始まる名前も候補に入れて、
// argv[0] の末尾で最終判定する（countRunning）。それ以外のプロセスの引数と環境変数は読まない。
private func candidateProcesses() -> [ProcInfo] {
    let capacity = Int(proc_listallpids(nil, 0)) + 64
    var pids = [pid_t](repeating: 0, count: capacity)
    let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
    var result: [ProcInfo] = []
    var name = [CChar](repeating: 0, count: 64)
    for pid in pids.prefix(max(0, count)) where pid > 0 {
        guard proc_name(pid, &name, UInt32(name.count)) > 0 else { continue }
        let comm = String(cString: name)
        guard comm.hasPrefix("claude") || comm.hasPrefix("codex") || ("0"..."9").contains(comm.first ?? " ") else { continue }
        if let info = readProcArgs(pid) { result.append(info) }
    }
    return result
}

public func runningDirs() -> Running { countRunning(candidateProcesses()) }

func json(_ path: String) -> JSON? {
    FileManager.default.contents(atPath: path).flatMap { try? JSONSerialization.jsonObject(with: $0) as? JSON }
}

// Codex の id_token（JWT）の中身からメールを取り出す。署名は確かめない（表示に使うだけ）
public func jwtEmail(_ token: String) -> String? {
    let parts = token.split(separator: ".")
    guard parts.count > 1 else { return nil }
    var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
    guard let data = Data(base64Encoded: payload), let claims = try? JSONSerialization.jsonObject(with: data) as? JSON else { return nil }
    return claims["email"] as? String
}

// 設定フォルダにログインしているアカウントのメール。.claude.json は数 MB になりうるので、更新時刻が同じ間は読み直さない
public final class EmailCache {
    private var entries: [String: (modified: Date?, email: String?)] = [:]
    public init() {}

    public func email(provider: String, dir: String) -> String? {
        let file = provider == "claude" ? (dir == defaultDir["claude"] ? home : dir) + "/.claude.json" : dir + "/auth.json"
        let modified = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
        if let entry = entries[file], entry.modified == modified { return entry.email }
        let email: String?
        if provider == "claude" {
            email = (json(file)?["oauthAccount"] as? JSON)?["emailAddress"] as? String
        } else {
            email = ((json(file)?["tokens"] as? JSON)?["id_token"] as? String).flatMap(jwtEmail)
        }
        entries[file] = (modified, email)
        return email
    }
}

// 動いているセッションの数を、表示中のアカウントの id ごとに数える。取得に失敗したアカウント（usage が nil）も数える。
// フォルダごとに、(1) 同じサービスで dir が一致する（リンク経由の別名も同じ）アカウント、(2) 無ければログイン情報のメールが一致するアカウント
// （重複排除で隠れたフォルダはここで表示中のものに数える）。どちらでもなければ数えない。email は (サービス, フォルダ) → メール
public func sessionsByAccount(_ running: Running, accounts: [Account], email: (String, String) -> String?) -> [String: Int] {
    var result: [String: Int] = [:]
    for (provider, dirs) in running {
        let candidates = accounts.filter { $0.provider == provider }
        for (dir, count) in dirs {
            let matched = candidates.first { normalizePath($0.dir) == normalizePath(dir) } ?? email(provider, dir).flatMap { mail in
                candidates.first { ($0.usage?.accountEmail ?? email(provider, $0.dir)) == mail }
            }
            if let matched { result[matched.id, default: 0] += count }
        }
    }
    return result
}
