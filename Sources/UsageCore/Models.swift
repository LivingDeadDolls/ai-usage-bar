// 上限の取得結果（枠・使用率・リセット時刻）と、設定フォルダごとのアカウントを表す値型。
import Foundation

public typealias JSON = [String: Any]

public struct RateWindow: Equatable, Sendable {
    public let usedPercent: Double?
    public let resetsAt: Date?
    public let windowMinutes: Int?
    public init(usedPercent: Double?, resetsAt: Date?, windowMinutes: Int?) {
        self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.windowMinutes = windowMinutes
    }
}

// モデル別の枠（"Fable" など）
public struct ExtraWindow: Equatable, Sendable {
    public let title: String?
    public let window: RateWindow
    public init(title: String?, window: RateWindow) { self.title = title; self.window = window }
}

public struct Usage: Equatable, Sendable {
    public let primary: RateWindow?     // 5 時間
    public let secondary: RateWindow?   // 週
    public let accountEmail: String?
    public let loginMethod: String?
    public var extraRateWindows: [ExtraWindow]?

    public init(primary: RateWindow?, secondary: RateWindow?, accountEmail: String?, loginMethod: String?,
                extraRateWindows: [ExtraWindow]? = nil) {
        self.primary = primary; self.secondary = secondary
        self.accountEmail = accountEmail; self.loginMethod = loginMethod
        self.extraRateWindows = extraRateWindows
    }

    // 標準で見せる枠: 週（secondary）。無ければ 5 時間（primary）
    public var main: RateWindow? { secondary ?? primary }

    // 折りたたむ枠: 週を見せているときの 5 時間枠と、モデル別の枠
    public var folded: [(title: String, window: RateWindow)] {
        var result: [(title: String, window: RateWindow)] = []
        if secondary != nil, let primary { result.append((windowTitle(primary), primary)) }
        for extra in extraRateWindows ?? [] {
            result.append(((extra.title ?? "").replacingOccurrences(of: " only", with: ""), extra.window))
        }
        return result
    }
}

public func windowTitle(_ window: RateWindow) -> String {
    switch window.windowMinutes {
    case 300: "5時間"; case 10080: "週"
    case let minutes? where minutes >= 40000: "月"   // Team の Codex は 28〜31 日の窓を返すことがある
    case let minutes?: "\(minutes / 60)時間"; default: ""
    }
}

public struct Account: Identifiable, Equatable, Sendable {
    public let provider: String    // claude / codex
    public let dir: String         // 設定フォルダ
    public let env: [String: String]
    public var usage: Usage?
    public var error: String?
    public var fetchedAt: Date?    // usage を取れた時刻。取得に失敗して前回の値を残しているときは、その前回の時刻
    // 同じフォルダを両サービスに書いても別のアカウントになるよう、サービス名を付ける
    public var id: String { provider + ":" + dir }

    public init(provider: String, dir: String, env: [String: String], usage: Usage? = nil, error: String? = nil, fetchedAt: Date? = nil) {
        self.provider = provider; self.dir = dir; self.env = env; self.usage = usage; self.error = error; self.fetchedAt = fetchedAt
    }
}
