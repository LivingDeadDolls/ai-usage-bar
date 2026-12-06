// CodexFetcher.swift: app-server の account/read と account/rateLimits/read の読み取り（実物の形）。
import Foundation
import Testing
@testable import UsageCore

@Suite struct CodexFetcherTests {
    // 週枠が primary に入って来るので、枠の種類は窓の長さで振り分ける
    @Test func weekInPrimaryIsSortedByWindowLength() throws {
        let codex = try #require(parseCodex(
            account: try obj(#"{"account":{"type":"chatgpt","email":"b@example.com","planType":"pro"}}"#),
            limits: try obj(#"{"rateLimits":{"primary":{"usedPercent":100,"windowDurationMins":10080,"resetsAt":1797000000},"secondary":null},"planType":"pro"}"#)))
        #expect(codex.primary == nil && codex.secondary?.usedPercent == 100 && codex.accountEmail == "b@example.com")
        #expect(codex.secondary?.resetsAt == Date(timeIntervalSince1970: 1797000000) && codex.loginMethod == "pro")
        #expect(codex.main?.usedPercent == 100 && codex.folded.isEmpty)
    }

    // 標準以外の枠（rateLimitsByLimitId の別キー）は詳細へ。タイトルは limitName（無ければ limitId）・窓の長さ
    @Test func nonStandardLimitsGoToFolded() throws {
        let standard = #""rateLimits":{"limitId":"codex","limitName":null,"primary":{"usedPercent":44,"windowDurationMins":10080,"resetsAt":1797066012},"secondary":null}"#
        let sameKeyOnly = try #require(parseCodex(account: nil, limits: try obj("{" + standard + #","rateLimitsByLimitId":{"codex":{"limitId":"codex","limitName":null,"primary":{"usedPercent":44,"windowDurationMins":10080}}}}"#)))
        #expect(sameKeyOnly.secondary?.usedPercent == 44 && sameKeyOnly.folded.isEmpty)
        let withSpark = try #require(parseCodex(account: nil, limits: try obj("{" + standard + #","rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":44,"windowDurationMins":10080}},"spark":{"limitId":"spark","limitName":"GPT-Spark","primary":{"usedPercent":5,"windowDurationMins":10080,"resetsAt":1797066012},"secondary":{"usedPercent":7,"windowDurationMins":300}},"other":{"limitId":"other","limitName":null,"primary":{"usedPercent":9,"windowDurationMins":300}}}}"#)))
        #expect(withSpark.secondary?.usedPercent == 44 && withSpark.folded.map(\.title) == ["other・5時間", "GPT-Spark・週", "GPT-Spark・5時間"])
        #expect(withSpark.folded[1].window.usedPercent == 5 && withSpark.folded[1].window.resetsAt == Date(timeIntervalSince1970: 1797066012))
    }

    // 5 時間・週・月がそろう場合（月は折りたたみへ）
    @Test func monthWindowGoesToFolded() throws {
        let team = try #require(parseCodex(account: nil, limits: try obj(#"{"rateLimits":{"primary":{"usedPercent":10,"windowDurationMins":300},"secondary":{"usedPercent":20,"windowDurationMins":43800}},"planType":"team"}"#)))
        #expect(team.primary?.usedPercent == 10 && team.secondary == nil && team.folded.map(\.title) == ["月"])
    }
}
