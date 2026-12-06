// LineClient: 普通の子とは話せて、SIGTERM を無視して黙る子（孫がパイプを握る）でも期限で read が nil、close が戻る。
// 直接の子は close で必ず回収され（ゾンビを残さない）、子孫はグループごと止まる。
// 時間を測る検査なので、同じ suite の中では 1 つずつ流す（ほかの suite とは並列になる）
import Foundation
import Testing
@testable import UsageCore

private let env = ["PATH": "/bin:/usr/bin"]

// 回収済みなら待つ子がもう無い
private func reaped(_ client: LineClient) -> Bool {
    var status: Int32 = 0
    return waitpid(client.pid, &status, WNOHANG) == -1 && errno == ECHILD
}

private func gone(_ pid: pid_t) -> Bool {
    for _ in 0..<20 { if kill(pid, 0) != 0 { return true }; usleep(50_000) }
    return false
}

// sh -c の script が $1 のファイルへ孫の pid を書くまで待って、(client, 孫の pid) を返す
private func grandchild(_ script: String, timeout: Double = 20) throws -> (client: LineClient, pid: pid_t) {
    let file = NSTemporaryDirectory() + "usagebar-test-pid-" + UUID().uuidString
    defer { try? FileManager.default.removeItem(atPath: file) }
    let client = try LineClient("/bin/sh", ["-c", script, "sh", file], env: env, timeout: timeout)
    for _ in 0..<50 {
        if let text = try? String(contentsOfFile: file, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return (client, pid) }
        usleep(100_000)
    }
    client.close()
    throw FetchError(errorDescription: "孫の pid が書かれない")
}

@Suite(.serialized) struct LineClientTests {
    @Test func talksToNormalChildAndReapsIt() throws {
        let echo = try LineClient("/bin/cat", [], env: env)
        try echo.send(["id": 1])
        #expect(echo.read { ($0["id"] as? Int) == 1 }?["id"] as? Int == 1)
        let closing = Date(); echo.close()
        #expect(Date().timeIntervalSince(closing) < 2)
        #expect(reaped(echo))
    }

    @Test func silentChildTimesOutAndClosePromptly() throws {
        let silent = try LineClient("/bin/sh", ["-c", #"trap "" TERM; sleep 8"#], env: env, timeout: 0.5)
        let reading = Date()
        #expect(silent.read { _ in true } == nil)
        #expect(Date().timeIntervalSince(reading) < 2)
        let closingSilent = Date(); silent.close()
        #expect(Date().timeIntervalSince(closingSilent) < 4 && reaped(silent))
    }

    // 子孫: SIGTERM を無視して黙る子が孫を起動していても、close のあとに孫が残らない（SIGTERM の無視は孫にも引き継がれるので SIGKILL まで届く）
    @Test func stubbornGrandchildIsKilled() throws {
        let stubborn = try grandchild(#"trap "" TERM; sleep 30 & echo $! > "$1"; sleep 30"#)
        #expect(kill(stubborn.pid, 0) == 0)
        stubborn.client.close()
        #expect(gone(stubborn.pid))
    }

    // 直接の子が自分で終わる通常の場合も、グループに残った補助プロセスは止める（取得用の CLI が残すものは不要）
    @Test func helperLeftByNormalChildIsKilled() throws {
        let normal = try grandchild(#"sleep 30 & echo $! > "$1"; cat"#)
        normal.client.close()
        #expect(gone(normal.pid) && reaped(normal.client))
    }

    // 孫を起動して応答せずにすぐ終わる子: 親が 1 に付け替わった孫も、グループなので止まる（孫が出力を握っているので read は期限で nil）
    @Test func orphanedGrandchildIsKilled() throws {
        let early = try grandchild(#"sleep 30 & echo $! > "$1"; exit 0"#, timeout: 0.5)
        #expect(early.client.read { _ in true } == nil)
        early.client.close()
        #expect(gone(early.pid) && reaped(early.client))
    }
}
