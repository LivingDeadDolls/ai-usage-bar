// 子プロセス（claude / codex）と 1 行 1 JSON で話す小さなクライアントと、実行ファイルの探索。
import Foundation

// Finder や launchd から起動すると PATH が最小になるので、claude / codex を探す場所を足す
let cliSearchPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

func which(_ name: String) -> String? {
    cliSearchPath.split(separator: ":").map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
}

struct FetchError: LocalizedError { let errorDescription: String? }

// 待っている応答以外の行（通知など）は読み飛ばす。
// CLI は専用のプロセスグループで起動し、close はグループごと止める（直接の子が先に終わっても子孫が残らない）。
// 期限（生成からの通算）を過ぎると read は nil を返し、close は子が SIGTERM を無視しても孫がパイプを握っていても戻る
public final class LineClient {
    public let pid: pid_t   // プロセスグループの ID でもある
    private let input: FileHandle, output: FileHandle   // 親側の端
    private var reaped = false
    var buffer = Data()
    private let deadline: UInt64   // DispatchTime の uptimeNanoseconds
    // パイプを作ってから子側の端を閉じるまでの間に、同時実行の別の spawn へ端が漏れないよう直列にする
    private static let spawnLock = NSLock()

    public init(_ exe: String, _ args: [String], env: [String: String], cwd: String? = nil, timeout: Double = 20) throws {
        deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1_000_000_000)
        Self.spawnLock.lock(); defer { Self.spawnLock.unlock() }
        func fail(_ what: String, _ code: Int32) -> FetchError { FetchError(errorDescription: "\(what): \(String(cString: strerror(code)))") }
        var toChild: [Int32] = [0, 0], fromChild: [Int32] = [0, 0]
        guard pipe(&toChild) == 0 else { throw fail("pipe を作れない", errno) }
        guard pipe(&fromChild) == 0 else {
            let code = errno; Darwin.close(toChild[0]); Darwin.close(toChild[1])
            throw fail("pipe を作れない", code)
        }
        // 子へは dup2 で 0 / 1 に渡すので、元の 4 本は exec で閉じる（dup2 先の FD_CLOEXEC は外れる）
        for fd in toChild + fromChild { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        var attr: posix_spawnattr_t?, actions: posix_spawn_file_actions_t?
        posix_spawnattr_init(&attr); posix_spawn_file_actions_init(&actions)
        defer { posix_spawnattr_destroy(&attr); posix_spawn_file_actions_destroy(&actions) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)   // 子が自分の PID のグループの長になる
        posix_spawn_file_actions_adddup2(&actions, toChild[0], 0)
        posix_spawn_file_actions_adddup2(&actions, fromChild[1], 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        if let cwd { posix_spawn_file_actions_addchdir_np(&actions, cwd) }
        let argv = ([exe] + args).map { strdup($0) } + [nil]
        let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var child: pid_t = 0
        let status = posix_spawn(&child, exe, &actions, &attr, argv, envp)
        Darwin.close(toChild[0]); Darwin.close(fromChild[1])
        guard status == 0 else {
            Darwin.close(toChild[1]); Darwin.close(fromChild[0])
            throw fail("\(exe) を起動できない", status)
        }
        pid = child
        input = FileHandle(fileDescriptor: toChild[1], closeOnDealloc: true)
        output = FileHandle(fileDescriptor: fromChild[0], closeOnDealloc: true)
    }

    public func send(_ object: JSON) throws {
        var data = try JSONSerialization.data(withJSONObject: object); data.append(10)
        try input.write(contentsOf: data)
    }

    public func read(until match: (JSON) -> Bool) -> JSON? {
        let fd = output.fileDescriptor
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

    // 入力を閉じると両 CLI とも自分で終わる。そのあと、直接の子が終わっていても生きていても、グループ全体へ SIGTERM、
    // 1 秒待って残れば SIGKILL を送る。正常に終わったあとに残る CLI の補助プロセスも不要なので止めてよい。
    // 直接の子は必ず waitpid で回収する（回収前のゾンビはグループに残って見えるので、待つ間も回収を試す）
    public func close() {
        try? input.close()
        waitUntil(seconds: 1) { reap() }
        kill(-pid, SIGTERM)
        if !waitUntil(seconds: 1, { reap() && groupGone() }) { kill(-pid, SIGKILL) }
        waitUntil(seconds: 1) { reap() }   // SIGKILL のあとなら戻る
        try? output.close()
    }

    private func groupGone() -> Bool { kill(-pid, 0) != 0 && errno == ESRCH }

    // 直接の子を回収できた（または既に回収済み）なら true
    private func reap() -> Bool {
        if reaped { return true }
        var status: Int32 = 0
        let result = waitpid(pid, &status, WNOHANG)
        if result == pid || (result < 0 && errno != EINTR) { reaped = true }
        return reaped
    }

    @discardableResult
    private func waitUntil(seconds: Int, _ done: () -> Bool) -> Bool {
        for _ in 0..<(seconds * 100) { if done() { return true }; usleep(10_000) }
        return done()
    }
}
