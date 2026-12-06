// カードとメニューバーで共通の部品: 使用率の色、リセット時刻の文言、進捗バー、ドーナツ、サービスのアイコン。
import SwiftUI
import UsageCore

func color(_ used: Double) -> Color { used < 50 ? .green : used < 80 ? .orange : .red }

// DateFormatter は作るのが重いので使い回す。タイムゾーンの変更には autoupdatingCurrent で追従する
private func resetFormatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ja_JP"); formatter.timeZone = .autoupdatingCurrent
    formatter.dateFormat = format
    return formatter
}
private let timeOnly = resetFormatter("H:mm")
private let dateAndTime = resetFormatter("M/d(E) H:mm")

func clockText(_ date: Date) -> String { timeOnly.string(from: date) }

func resetText(_ date: Date?) -> String {
    guard let date else { return "" }
    return "リセット " + (Calendar.current.isDate(date, inSameDayAs: Date()) ? timeOnly : dateAndTime).string(from: date)
}

struct Bar: View {
    let title: String
    let window: RateWindow
    var body: some View {
        let used = window.usedPercent ?? 0
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Text("使用 \(Int(used))%").bold().foregroundStyle(color(used))
                Spacer()
                Text(resetText(window.resetsAt)).foregroundStyle(.secondary)
            }.font(.system(size: 11))
            // ProgressView は、ライトモードで tint を無視して青く塗ることがあるので、自前の図形で描く。
            // 0% でも端が見えるよう、幅は 1% 以上にする（ドーナツと同じ）
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(color(used)).frame(width: geometry.size.width * min(max(used, 1), 100) / 100)
                }
            }
            .frame(height: 5)
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityValue("\(Int(used))%")
        }
    }
}

// メニューバーのドーナツ。カードの標準表示と同じ枠（週。無ければ 5 時間）の使用率
struct Donut: View {
    let used: Double?
    var active = false   // セッションが動いている。パネルの「使用中」と同じ青の点を右下に置く
    var body: some View {
        ZStack {
            Circle().stroke(Color.gray.opacity(0.4), lineWidth: 3)
            if let used {
                Circle().trim(from: 0, to: max(used, 1) / 100)
                    .stroke(color(used), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: 13, height: 13)
        // ステータスのバッジのように右下へ重ねる。縁取りでドーナツの線と分ける
        .overlay(alignment: .bottomTrailing) {
            if active {
                Circle().fill(.blue).frame(width: 6, height: 6)
                    .overlay(Circle().stroke(.black, lineWidth: 1.2))
                    .offset(x: 2, y: 2)
            }
        }
        .padding(1.5)
    }
}

// Orca と同じアイコン（Orca の agent-catalog から取り出した SVG）。Codex は文字色に合わせて塗る
struct ProviderIcon: View {
    // 描画のたびにファイルを読まないよう、読んだ画像は持っておく
    private static var images: [String: NSImage] = [:]
    let provider: String
    let size: CGFloat
    var mono = false   // メニューバーでは Claude のマークも文字色の単色にする
    var body: some View {
        if let image = Self.image(provider) {
            Image(nsImage: image).renderingMode(provider == "codex" || mono ? .template : .original)
                .resizable().foregroundStyle(.primary).frame(width: size, height: size)
        }
    }
    private static func image(_ name: String) -> NSImage? {
        if let cached = images[name] { return cached }
        let loaded = Bundle.main.image(forResource: name)
        images[name] = loaded
        return loaded
    }
}
