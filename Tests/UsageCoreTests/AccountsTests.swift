// Accounts.swift の純粋な部分: 並べ替え・重複排除・前回の値の引き継ぎ・保存済みの id の読み替え。
// 設定ファイルの読み書き（discover）は DiscoverTests、取得を通した collect は CollectTests。
import Foundation
import Testing
@testable import UsageCore

@Suite struct AccountsTests {
    // 並べ替え: 上へ・下へ・自分自身・列にない id
    @Test func reorderMovesBeforeTarget() {
        #expect(reorder(["a", "b", "c"], move: "c", before: "a") == ["c", "a", "b"])
        #expect(reorder(["a", "b", "c"], move: "a", before: "c") == ["b", "c", "a"])
        #expect(reorder(["a", "b", "c"], move: "b", before: "b") == ["a", "b", "c"])
        #expect(reorder(["a", "b", "c"], move: "x", before: "a") == ["a", "b", "c"])
    }

    // 同じメールは先のほうだけ残る。メールが取れていないものは残す
    @Test func dedupeKeepsFirstOfSameEmail() {
        #expect(dedupe([codexAccount("1", email: "a"), codexAccount("2", email: "a"), codexAccount("3", email: nil), codexAccount("4", email: nil)]).map(\.dir) == ["1", "3", "4"])
    }

    // 取得に失敗しても前回の値を残す: 成功は新しい値で error なし。失敗は、前回があれば前回の値と時刻に新しい error、無ければ値なしと error。
    // 前回に値が無い・別の id の前回は使わない。失敗が続いても、残すのは最後に成功した時刻
    @Test func mergeKeepsPreviousValueOnFailure() {
        let (earlier, later) = (Date(timeIntervalSince1970: 1_799_990_000), Date(timeIntervalSince1970: 1_800_000_000))
        let oldUsage = Usage(primary: nil, secondary: RateWindow(usedPercent: 10, resetsAt: nil, windowMinutes: 10080), accountEmail: "a", loginMethod: nil)
        let newUsage = Usage(primary: nil, secondary: RateWindow(usedPercent: 20, resetsAt: nil, windowMinutes: 10080), accountEmail: "a", loginMethod: nil)
        let kept = Account(provider: "codex", dir: "/1", env: [:], usage: oldUsage, error: "古い失敗", fetchedAt: earlier)
        let success = merge(previous: [kept], fetched: Account(provider: "codex", dir: "/1", env: [:], usage: newUsage), now: later)
        #expect(success.usage == newUsage && success.error == nil && success.fetchedAt == later)
        let failure = Account(provider: "codex", dir: "/1", env: [:], error: "通信できない")
        let held = merge(previous: [kept], fetched: failure, now: later)
        #expect(held.usage == oldUsage && held.error == "通信できない" && held.fetchedAt == earlier)
        #expect(merge(previous: [held], fetched: failure, now: later) == held)   // 失敗が続いても同じ
        let bare = merge(previous: [Account(provider: "codex", dir: "/1", env: [:], error: "x"), Account(provider: "claude", dir: "/1", env: [:], usage: oldUsage, fetchedAt: earlier)], fetched: failure, now: later)
        #expect(bare.usage == nil && bare.error == "通信できない" && bare.fetchedAt == nil)
        #expect(merge(previous: [], fetched: failure, now: later).usage == nil)
        // 残した値のメールで重複排除する（失敗した回にカードが増えない）
        #expect(dedupe([codexAccount("1", email: "a"), held, codexAccount("3", email: "b")]).map(\.dir) == ["1", "3"])
    }

    // 保存済みの並び・開閉の読み替え: "/" で始まる古い形式だけ、そのパスを dir に持つ id へ（両サービスにあれば両方）。該当が無い値は残す
    @Test func migrateIDsConvertsOldPaths() {
        let old = [Account(provider: "claude", dir: "/a", env: [:]), Account(provider: "codex", dir: "/a", env: [:]), Account(provider: "claude", dir: "/b", env: [:])]
        #expect(migrateIDs(["/b", "/a", "claude:/c", "/zz"], accounts: old) == ["claude:/b", "claude:/a", "codex:/a", "claude:/c", "/zz"])
        #expect(migrateIDs(migrateIDs(["/a"], accounts: old), accounts: old) == ["claude:/a", "codex:/a"])   // 読み替え済みは変わらない
    }
}
