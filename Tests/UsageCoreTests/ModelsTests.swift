// Models.swift: 標準で見せる枠・折りたたむ枠・枠のタイトル・アカウントの id。
import Foundation
import Testing
@testable import UsageCore

@Suite struct ModelsTests {
    // 標準は週、折りたたみは 5 時間とモデル別
    @Test func mainIsWeekAndFoldedHoldsFiveHourAndModelScoped() throws {
        let fable = try fableUsage()
        #expect(fable.main?.usedPercent == 30)
        #expect(fable.folded.map(\.title) == ["5時間", "Fable"] && fable.folded[1].window.usedPercent == 26)
        #expect(try windowTitle(#require(fable.primary)) == "5時間" && windowTitle(#require(fable.secondary)) == "週")
    }

    // 週が無いときは 5 時間を標準に出し、折りたたみには入れない
    @Test func fiveHourIsMainWhenNoWeek() throws {
        let onlyFive = Usage(primary: try fableUsage().primary, secondary: nil, accountEmail: nil, loginMethod: nil)
        #expect(onlyFive.main?.windowMinutes == 300 && onlyFive.folded.isEmpty)
    }

    // id は「サービス:フォルダ」。同じフォルダを両サービスに書いても別になる
    @Test func idIncludesProvider() {
        #expect(Account(provider: "claude", dir: "/x", env: [:]).id == "claude:/x" && Account(provider: "codex", dir: "/x", env: [:]).id == "codex:/x")
    }
}
