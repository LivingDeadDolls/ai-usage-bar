// Sessions.swift: 動いているセッションの数え方、KERN_PROCARGS2 の解釈、JWT のメール、表示中のアカウントへの割り当て。
import Foundation
import Testing
@testable import UsageCore

@Suite struct SessionsTests {
    // 空白を含むフォルダ、環境変数なし（既定のフォルダ）、パス付きの名前、対象外のプロセス
    @Test func countRunningGroupsByProviderAndDir() {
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
        #expect(countRunning(processes) == ["claude": ["/a b/home": 2], "codex": [defaultDir["codex"]!: 1]])
    }

    // KERN_PROCARGS2 のバイト列: argc、実行パス、詰め物の NUL、argv、環境変数
    @Test func parseProcArgsReadsArgvAndEnv() {
        func nul(_ strings: [String]) -> [UInt8] { strings.flatMap { Array($0.utf8) + [0] } }
        let raw = withUnsafeBytes(of: Int32(2)) { Array($0) } + nul(["/h/.local/bin/claude"]) + [0, 0, 0]
            + nul(["claude", "-p", "CODEX_HOME=/dec"]) + nul(["CLAUDE_CONFIG_DIR=/a b/home", "TERM=x"]) + [0, 0]
        let parsed = parseProcArgs(raw)
        #expect(parsed?.exec == "/h/.local/bin/claude" && parsed?.argv == ["claude", "-p"])
        #expect(parsed?.env == ["CODEX_HOME=/dec", "CLAUDE_CONFIG_DIR=/a b/home", "TERM=x"])
        #expect(parseProcArgs([1, 0]) == nil)
    }

    // JWT の 2 番目の区切りに {"email":"a@example.com"}（base64url、パディングなし）
    @Test func jwtEmailReadsPayload() {
        #expect(jwtEmail("x.eyJlbWFpbCI6ImFAZXhhbXBsZS5jb20ifQ.y") == "a@example.com")
        #expect(jwtEmail("broken") == nil)
    }

    // 取得に失敗した（usage が nil の）アカウントでも dir が一致すれば数える。
    // dir が違ってもログイン情報のメールが一致すれば表示中のアカウントに数える（失敗したアカウントのメールは dir から読む）。どれにも当たらなければ数えない
    @Test func sessionsAreAssignedByDirThenEmail() {
        let failed = Account(provider: "codex", dir: "/1", env: [:])
        let mails = ["codex:/1": "q", "codex:/hidden": "a", "codex:/hidden2": "q", "codex:/other": "z"]
        let assigned = sessionsByAccount(
            ["codex": ["/1": 2, "/2": 1, "/hidden": 1, "/hidden2": 1, "/other": 1, "/none": 1], "claude": ["/1": 1]],
            accounts: [failed, codexAccount("/2", email: "a")]) { mails[$0 + ":" + $1] }
        #expect(assigned == ["codex:/1": 3, "codex:/2": 2])
    }

    // リンクと実体は同じフォルダ: どちらで動いていても同じアカウントに数える
    @Test func symlinkAndRealDirCountAsSameAccount() throws {
        let sandbox = Sandbox(); defer { sandbox.remove() }
        let realDir = try sandbox.loginDir("real"), linkDir = sandbox.base + "/link"
        try FileManager.default.createSymbolicLink(atPath: linkDir, withDestinationPath: realDir)
        #expect(sessionsByAccount(["codex": [linkDir: 1, realDir: 2]], accounts: [codexAccount(realDir, email: "a")]) { _, _ in nil } == ["codex:" + realDir: 3])
    }
}
