// テスト共通の道具: JSON の読み込み、実物を縮めた応答、テストごとに専用の一時フォルダ。
import Foundation
import Testing
@testable import UsageCore

func obj(_ text: String) throws -> JSON {
    try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON)
}

func utcDate(_ text: String) throws -> Date {
    try #require(ISO8601DateFormatter().date(from: text))
}

// Claude（claude -p の get_usage と initialize の account。実物を縮めたもの）
func fableUsage() throws -> Usage {
    try #require(parseClaude(
        account: try obj(#"{"email":"a@example.com","subscriptionType":"Claude Team"}"#),
        usage: try obj(#"{"subscription_type":"team","rate_limits":{"five_hour":{"utilization":63,"resets_at":"2026-12-05T16:40:00.307410+00:00"},"seven_day":{"utilization":30,"resets_at":"2026-12-07T12:00:00+00:00"},"model_scoped":[{"display_name":"Fable","utilization":26,"resets_at":"2026-12-07T12:00:00+00:00"}]}}"#)))
}

// メールだけが決まっている Codex のアカウント（重複排除・セッションの割り当て用）
func codexAccount(_ dir: String, email: String?) -> Account {
    Account(provider: "codex", dir: dir, env: [:], usage: email.map { Usage(primary: nil, secondary: nil, accountEmail: $0, loginMethod: nil) })
}

// テストごとの一時フォルダ。名前に UUID を入れるので、並列に走っても重ならない。本物の ~/.config/usagebar などは触らない。
// 後始末は各テストの defer で remove を呼ぶ（deinit だと最後の使用の直後に消えて、テストの途中で消える恐れがある）
struct Sandbox {
    let base = NSTemporaryDirectory() + "usagebar-test-" + UUID().uuidString
    private let fm = FileManager.default

    init() { try? fm.createDirectory(atPath: base, withIntermediateDirectories: true) }

    func remove() { try? fm.removeItem(atPath: base) }

    // ログイン情報のあるフォルダ（Claude は .claude.json、Codex は auth.json）
    func loginDir(_ name: String, login: Bool = true) throws -> String {
        let dir = base + "/" + name
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if login { for file in [".claude.json", "auth.json"] { fm.createFile(atPath: dir + "/" + file, contents: Data("{}".utf8)) } }
        return dir
    }

    func write(_ file: String, _ text: String) throws { try Data(text.utf8).write(to: URL(fileURLWithPath: file)) }

    // 読めないときは nil（期待値と比べたとき、空と取り違えない）
    func bytes(_ file: String) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: file)) }
    func text(_ file: String) -> String? { try? String(contentsOfFile: file, encoding: .utf8) }
    func saved(_ file: String) -> [String: [String]]? {
        bytes(file).flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) }
    }
}
