// 子プロセス（claude / codex）と 1 行 1 JSON で話す小さなクライアントと、実行ファイルの探索。
import Foundation

// Finder や launchd から起動すると PATH が最小になるので、claude / codex を探す場所を足す
let cliSearchPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

func which(_ name: String) -> String? {
    cliSearchPath.split(separator: ":").map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
}

struct FetchError: LocalizedError { let errorDescription: String? }

// 待っている応答以外の行（通知など）は読み飛ばす。
// 期限（生成からの通算）を過ぎると read は nil を返し、close は子が SIGTERM を無視しても孫がパイプを握っていても戻る
public final class LineClient {
    let process = Process(), input = Pipe(), output = Pipe()
    var buffer = Data()
    private let deadline: UInt64   // DispatchTime の uptimeNanoseconds

    public init(_ exe: String, _ args: [String], env: [String: String], cwd: String? = nil, timeout: Double = 20) throws {
        deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1_000_000_000)
        process.executableURL = URL(fileURLWithPath: exe); process.arguments = args; process.environment = env
        if let cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try process.run()
    }

    public func send(_ object: JSON) throws {
        var data = try JSONSerialization.data(withJSONObject: object); data.append(10)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    public func read(until match: (JSON) -> Bool) -> JSON? {
        let fd = output.fileHandleForReading.fileDescriptor
        while true {
            if let newline = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if let json = try? JSONSerialization.jsonObject(with: line) as? JSON, match(json) { return json }
                continue
            }
            // availableData は孫がパイプを握っていると期限なしに待ち続けるので、poll で期限つきに待つ
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return nil }
            var pending = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pending, 1, Int32(clamping: (deadline - now + 999_999) / 1_000_000))
            if ready < 0 { if errno == EINTR { continue }; return nil }
            if ready == 0 { continue }   // 期限切れ。先頭の判定で nil を返す
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            if count <= 0 { return nil }   // 0 は出力が閉じた
            buffer.append(contentsOf: chunk[0..<count])
        }
    }

    // 入力を閉じると両 CLI とも自分で終わる（そのときは何もしない）。終わらなければ SIGTERM、それでも残れば SIGKILL で回収する。
    // CLI が起動した補助プロセス（子孫）も同じ順で止める。子が死ぬと子孫の親が 1 に付け替わって辿れなくなるので、SIGTERM の前に集める
    public func close() {
        try? input.fileHandleForWriting.close()
        waitForExit(seconds: 1)
        if process.isRunning {
            let descendants = descendantPIDs(of: process.processIdentifier)
            process.terminate(); descendants.forEach { kill($0, SIGTERM) }
            waitForExit(seconds: 1)
            descendants.forEach { kill($0, SIGKILL) }   // 既に終わっていれば ESRCH で何も起きない
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()   // SIGKILL のあとなら戻る
        try? output.fileHandleForReading.close()
    }

    // shortcut: 1 つの親につき 256 子まで見る。CLI の補助プロセスはそこまで増えない
    func descendantPIDs(of pid: pid_t) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 256)
        let count = Int(proc_listchildpids(pid, &pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        let children = pids.prefix(max(0, count)).filter { $0 > 0 }
        return children + children.flatMap { descendantPIDs(of: $0) }
    }

    private func waitForExit(seconds: Int) {
        for _ in 0..<(seconds * 10) where process.isRunning { usleep(100_000) }
    }
}
