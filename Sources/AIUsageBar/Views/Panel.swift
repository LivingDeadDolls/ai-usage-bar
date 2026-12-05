// メニューバーをクリックして開くパネル。列（Codex / Claude Code）ごとにカードを並べ、ドラッグで並べ替える。
import SwiftUI
import UsageCore

struct Frames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

struct Panel: View {
    @ObservedObject var store: Store
    @State var target: String?  // ドラッグ中に重なっているカード
    @State var dragging: String?
    @State var offset: CGSize = .zero
    @State var frames: [String: CGRect] = [:]
    @AppStorage("collapsed") var collapsed = ""   // たたんでいる列（"claude,codex" の形）
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("AI 使用量").font(.headline)
                Spacer()
                if let time = store.updated { Text(time, style: .time).font(.caption).foregroundStyle(.secondary) }
                Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(store.loading)
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }.buttonStyle(.borderless)
            }
            if let error = store.configError {
                Text("accounts.json を読めない: \(error)").font(.caption2).foregroundStyle(.red).lineLimit(1).help(error)
            }
            HStack(alignment: .top, spacing: 12) {
                ForEach(["codex", "claude"], id: \.self) { provider in
                    VStack(alignment: .leading, spacing: 10) {
                        let folded = collapsed.split(separator: ",").contains(Substring(provider))
                        Button {
                            withAnimation {
                                var set = Set(collapsed.split(separator: ",").map(String.init))
                                if folded { set.remove(provider) } else { set.insert(provider) }
                                collapsed = set.sorted().joined(separator: ",")
                            }
                        } label: {
                            // アイコンがトグル。表示中は背景付き、非表示は薄くする（メニューバーからも消える）
                            HStack(spacing: 6) {
                                ProviderIcon(provider: provider, size: 16)
                                    .padding(4)
                                    .background(folded ? AnyShapeStyle(.clear) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 6))
                                    .opacity(folded ? 0.4 : 1)
                                if !folded { Text(provider == "claude" ? "Claude Code" : "Codex").font(.subheadline.bold()) }
                                if !folded { Spacer() }
                            }.contentShape(Rectangle())
                            .help(folded ? "表示する" : "隠す")
                        }
                        .buttonStyle(.plain).padding(.top, 2)
                        // メニューバーのパネルではシステムのドラッグ＆ドロップ（draggable）が届かないので、DragGesture で動かす
                        if !folded { ForEach(store.column(provider)) { account in
                            Card(account: account, sessions: store.sessionCount(account))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.blue, lineWidth: target == account.id ? 2 : 0))
                                .background(GeometryReader { proxy in
                                    Color.clear.preference(key: Frames.self, value: [account.id: proxy.frame(in: .named("panel"))])
                                })
                                .offset(dragging == account.id ? offset : .zero)
                                .zIndex(dragging == account.id ? 1 : 0)
                                .opacity(dragging == account.id ? 0.85 : 1)
                                .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("panel"))
                                    .onChanged { drag in
                                        dragging = account.id; offset = drag.translation
                                        let ids = store.column(provider).map(\.id)
                                        target = frames.first { $0.key != account.id && ids.contains($0.key) && $0.value.contains(drag.location) }?.key
                                    }
                                    .onEnded { _ in
                                        withAnimation {
                                            if let target { store.move(account.id, before: target, in: provider) }
                                            dragging = nil; offset = .zero; target = nil
                                        }
                                    })
                        } }
                    }
                    // たたんだ列は見出しの幅まで縮める。fixedSize が無いと見出しの文字が押しつぶされて縦に折り返す
                    .frame(width: collapsed.split(separator: ",").contains(Substring(provider)) ? nil : 316)
                    .fixedSize(horizontal: collapsed.split(separator: ",").contains(Substring(provider)), vertical: false)
                }
            }
        }
        .padding(12)
        .coordinateSpace(name: "panel")
        .onPreferenceChange(Frames.self) { frames = $0 }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in store.updateSessions() }
    }
}
