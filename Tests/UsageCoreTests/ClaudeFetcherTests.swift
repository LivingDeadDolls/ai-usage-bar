// ClaudeFetcher.swift: claude -p の get_usage と initialize の account の読み取り。
import Foundation
import Testing
@testable import UsageCore

@Suite struct ClaudeFetcherTests {
    @Test func parsesFiveHourWeekAndPlan() throws {
        let fable = try fableUsage()
        #expect(fable.accountEmail == "a@example.com" && fable.loginMethod == "Team")
        #expect(fable.primary?.usedPercent == 63 && fable.primary?.windowMinutes == 300)
        #expect(abs((fable.primary?.resetsAt?.timeIntervalSince(try utcDate("2026-12-05T16:40:00Z")) ?? 1) - 0.30741) < 0.001)
        #expect(fable.secondary?.resetsAt == (try utcDate("2026-12-07T12:00:00Z")))   // 小数秒なしも読める
    }

    // Ultra は five_hour が null。account が取れなくても subscription_type でプランを出す
    @Test func ultraHasNoFiveHourAndFallsBackToSubscriptionType() throws {
        let ultra = try #require(parseClaude(account: nil, usage: try obj(#"{"subscription_type":"max","rate_limits":{"five_hour":null,"seven_day":{"utilization":2}}}"#)))
        #expect(ultra.primary == nil && ultra.main?.usedPercent == 2 && ultra.loginMethod == "max" && ultra.folded.isEmpty)
    }

    @Test func unavailableRateLimitsIsNil() throws {
        #expect(parseClaude(account: nil, usage: try obj(#"{"rate_limits_available":false}"#)) == nil)
    }
}
