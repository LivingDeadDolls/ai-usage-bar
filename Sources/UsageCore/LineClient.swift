// 子プロセス（claude / codex）と 1 行 1 JSON で話す小さなクライアントと、実行ファイルの探索。
import Foundation

// Finder や launchd から起動すると PATH が最小になるので、claude / codex を探す場所を足す
let cliSearchPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

func which(_ name: String) -> String? {
    cliSearchPath.split(separator: ":").map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
}

struct FetchError: LocalizedError { let errorDescription: String? }

// 待っている応答以外の行（通知など）は読み飛ばす
final class LineClient {
    let process = Process(), input = Pipe(), output = Pipe()
    var buffer = Data()

    init(_ exe: String, _ args: [String], env: [String: String], cwd: String? = nil, timeout: Double = 20) throws {
        process.executableURL = URL(fileURLWithPath: exe); process.arguments = args; process.environment = env
        if let cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try process.run()
        // 応答が来ないまま固まったら止める。止まると出力が閉じ、read は nil を返す
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [process] in if process.isRunning { process.terminate() } }
    }

    func send(_ object: JSON) throws {
        var data = try JSONSerialization.data(withJSONObject: object); data.append(10)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    func read(until match: (JSON) -> Bool) -> JSON? {
        while true {
            if let newline = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if let json = try? JSONSerialization.jsonObject(with: line) as? JSON, match(json) { return json }
                continue
            }
            let chunk = output.fileHandleForReading.availableData   // 届くまで待つ。空なら出力が閉じた
            if chunk.isEmpty { return nil }
            buffer.append(chunk)
        }
    }

    // 入力を閉じると両 CLI とも自分で終わる。終わらなければ止める
    func close() {
        try? input.fileHandleForWriting.close()
        for _ in 0..<30 where process.isRunning { usleep(100_000) }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }
}
