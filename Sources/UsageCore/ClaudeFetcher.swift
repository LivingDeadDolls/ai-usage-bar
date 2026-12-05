// Claude Code の上限取得。claude -p を stream-json で起動し、制御要求 initialize（本人情報）と get_usage（上限）を送る。
import Foundation

// Claude の resets_at は "2026-12-07T12:00:00.307437+00:00" のように小数秒付きのことがある
private let isoWithFraction: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()
private let isoWithoutFraction = ISO8601DateFormatter()

func isoDate(_ value: Any?) -> Date? {
    guard let text = value as? String else { return nil }
    return isoWithFraction.date(from: text) ?? isoWithoutFraction.date(from: text)
}

// initialize の account と get_usage の応答から作る
public func parseClaude(account: JSON?, usage: JSON) -> Usage? {
    guard let limits = usage["rate_limits"] as? JSON else { return nil }
    func window(_ key: String, _ minutes: Int) -> RateWindow? {
        guard let w = limits[key] as? JSON else { return nil }
        return RateWindow(usedPercent: w["utilization"] as? Double, resetsAt: isoDate(w["resets_at"]), windowMinutes: minutes)
    }
    let extras = (limits["model_scoped"] as? [JSON] ?? []).map {
        ExtraWindow(title: $0["display_name"] as? String,
                    window: RateWindow(usedPercent: $0["utilization"] as? Double, resetsAt: isoDate($0["resets_at"]), windowMinutes: 10080))
    }
    // subscriptionType は "Claude Team" の形。無ければ get_usage の subscription_type（"team"）
    let plan = (account?["subscriptionType"] as? String)?.replacingOccurrences(of: "Claude ", with: "")
        ?? (usage["subscription_type"] as? String)
    return Usage(primary: window("five_hour", 300), secondary: window("seven_day", 10080),
                 accountEmail: account?["email"] as? String, loginMethod: plan, extraRateWindows: extras)
}

func fetchClaude(_ env: [String: String]) throws -> Usage {
    guard let exe = which("claude") else { throw FetchError(errorDescription: "claude が見つからない") }
    // 作業フォルダは空の専用フォルダ。--no-session-persistence で会話の記録も残さない
    let cwd = home + "/Library/Caches/ai-usage-bar"
    try? FileManager.default.createDirectory(atPath: cwd, withIntermediateDirectories: true)
    // フックを止めないと、利用者の SessionStart フックが 5 分ごとに動いてしまう
    let settings = #"{"remoteControlAtStartup":false,"disableAllHooks":true}"#
    let client = try LineClient(exe, ["--strict-mcp-config", "--settings", settings, "--no-session-persistence",
                                      "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"],
                                env: env, cwd: cwd)
    defer { client.close() }
    func request(_ id: String, _ body: JSON) throws -> JSON? {
        try client.send(["type": "control_request", "request_id": id, "request": body])
        let reply = client.read { ($0["type"] as? String) == "control_response" && (($0["response"] as? JSON)?["request_id"] as? String) == id }
        let response = reply?["response"] as? JSON
        if let message = response?["error"] as? String { throw FetchError(errorDescription: message) }
        return response?["response"] as? JSON
    }
    let account = try request("init", ["subtype": "initialize"])?["account"] as? JSON
    guard let usage = try request("usage", ["subtype": "get_usage", "skip_behaviors": true]) else {
        throw FetchError(errorDescription: "claude から応答が無い（ログインしていない可能性）")
    }
    guard let parsed = parseClaude(account: account, usage: usage) else {
        throw FetchError(errorDescription: "上限を取れない（rate_limits_available: \(usage["rate_limits_available"] ?? "?"))")
    }
    return parsed
}
