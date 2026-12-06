// アカウント 1 件のカード。標準の枠を 1 本出し、5 時間やモデル別の枠は「詳細」で折りたたむ。取得に失敗したときは前回の値に警告の印を付ける。
import SwiftUI
import UsageCore

struct Card: View {
    let account: Account
    var sessions = 0   // このアカウントで動いているセッションの数
    @AppStorage("expanded") var expanded = ""   // 折りたたみを開いているアカウント（id を改行で区切る）
    var body: some View {
        let active = sessions > 0
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let plan = account.usage?.loginMethod {
                    let team = plan.lowercased().contains("team")
                    Image(systemName: team ? "person.3.fill" : "person.fill")
                        .foregroundStyle(team ? Color.purple : Color.gray).font(.system(size: 11))
                        .frame(width: 22).help(team ? "Team" : plan.capitalized)
                }
                Text(account.usage?.accountEmail ?? (account.dir as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.head)
                // 取得に失敗して前回の値を出しているとき（値が無いときは下の赤字）
                if account.usage != nil, let error = account.error {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.system(size: 10))
                        .help("取得に失敗（前回 \(account.fetchedAt.map(clockText) ?? "?") の値を表示中）: \(error)")
                }
                if active {
                    Text("使用中 \(sessions)").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(.blue, in: Capsule())
                }
                Spacer()
                Text(account.usage?.loginMethod?.capitalized ?? "").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            if let usage = account.usage {
                if let window = usage.main { Bar(title: windowTitle(window), window: window) }
                let more = usage.folded
                if !more.isEmpty {
                    let open = expanded.split(separator: "\n").contains(Substring(account.id))
                    Button {
                        withAnimation {
                            var set = Set(expanded.split(separator: "\n").map(String.init))
                            if open { set.remove(account.id) } else { set.insert(account.id) }
                            expanded = set.sorted().joined(separator: "\n")
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: open ? "chevron.down" : "chevron.right")
                            Text("詳細")
                        }
                        .font(.system(size: 10)).foregroundStyle(.secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if open { ForEach(more.indices, id: \.self) { Bar(title: more[$0].title, window: more[$0].window) } }
                }
            } else if let error = account.error {
                Text(error).font(.system(size: 10)).foregroundStyle(.red).lineLimit(2)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .padding(10)
        .background(active ? AnyShapeStyle(.blue.opacity(0.15)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: RoundedRectangle(cornerRadius: 8))
    }
}
