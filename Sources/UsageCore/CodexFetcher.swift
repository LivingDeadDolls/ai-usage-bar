// Codex の上限取得。codex app-server（JSON-RPC）に account/read と account/rateLimits/read を送る。
import Foundation

// account/read と account/rateLimits/read の result から作る。枠の種類は位置ではなく窓の長さで見分ける
public func parseCodex(account: JSON?, limits: JSON) -> Usage? {
    guard let rateLimits = limits["rateLimits"] as? JSON else { return nil }
    var five: RateWindow?, week: RateWindow?, extras: [ExtraWindow] = []
    for key in ["primary", "secondary"] {
        guard let w = rateLimits[key] as? JSON else { continue }
        let minutes = (w["windowDurationMins"] as? NSNumber)?.intValue
        let window = RateWindow(usedPercent: (w["usedPercent"] as? NSNumber)?.doubleValue,
                                resetsAt: (w["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
                                windowMinutes: minutes)
        switch minutes {
        case 300: five = window
        case 10080: week = window
        default: extras.append(ExtraWindow(title: windowTitle(window), window: window))
        }
    }
    let info = account?["account"] as? JSON
    return Usage(primary: five, secondary: week, accountEmail: info?["email"] as? String,
                 loginMethod: (info?["planType"] as? String) ?? (limits["planType"] as? String), extraRateWindows: extras)
}

func fetchCodex(_ env: [String: String]) throws -> Usage {
    guard let exe = which("codex") else { throw FetchError(errorDescription: "codex が見つからない") }
    let client = try LineClient(exe, ["-s", "read-only", "-a", "never", "app-server"], env: env)
    defer { client.close() }
    func call(_ id: Int, _ method: String) throws -> JSON? {
        var params: JSON = [:]
        if method == "initialize" { params["clientInfo"] = ["name": "ai-usage-bar", "version": "0.1"] }
        try client.send(["id": id, "method": method, "params": params])
        let reply = client.read { ($0["id"] as? Int) == id }
        if let message = (reply?["error"] as? JSON)?["message"] as? String { throw FetchError(errorDescription: message) }
        return reply?["result"] as? JSON
    }
    guard try call(1, "initialize") != nil else { throw FetchError(errorDescription: "codex app-server が応答しない") }
    try client.send(["method": "initialized", "params": [String: Any]()])
    let account = try call(2, "account/read")
    guard let limits = try call(3, "account/rateLimits/read"), let usage = parseCodex(account: account, limits: limits) else {
        throw FetchError(errorDescription: "上限を取れない（ログインしていない可能性）")
    }
    return usage
}
