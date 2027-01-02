import QuickLook
import SwiftData
import SwiftUI

/// 返信のつながりだけを抜き出したトーク。ここから送ると、いちばん下のメッセージへの返信になる
struct TreeSheet: View {
    let room: Room
    /// 開くもとになったメッセージ
    let id: String

    /// このシートだけの、入力や長押しの状態
    @State private var talk: Talk
    /// 開いている枝。元のメッセージの番号
    @State private var opened: Set<String> = []
    @State private var position = ScrollPosition(idType: String.self, edge: .bottom)
    @Query private var messages: [Message]
    @Environment(\.dismiss) private var dismiss

    init(room: Room, id: String) {
        self.room = room
        self.id = id
        _talk = State(initialValue: Talk(room: room, isThread: true))
        let key = room.id
        _messages = Query(filter: #Predicate { $0.roomID == key }, sort: [SortDescriptor(\Message.seq), SortDescriptor(\Message.sentAt)])
    }

    /// 話の流れの1行と、その下にたたんでおく、ほかの返信
    private struct Step: Identifiable {
        let row: TalkRow
        var branches: [TalkRow] = []
        var id: String { row.id }
    }

    var body: some View {
        let steps = steps(), last = steps.last?.row.last.id
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(steps) { step in
                        TalkRowView(row: step.row, talk: talk)
                        if !step.branches.isEmpty { branch(step) }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .background { MenuFinder(menu: talk.menu) }
            }
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    InputBar(talk: talk)
                    if talk.dock.showsPanel { StickerPanel(talk: talk).frame(height: 280).transition(.move(edge: .bottom).combined(with: .opacity)) }
                }
                .animation(.snappy(duration: 0.25), value: talk.dock.showsPanel)
            }
            .background { BackdropView(id: Backdrop.chosen(room.id)).ignoresSafeArea() }
            .navigationTitle("返信ツリー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseButton { dismiss() } }
        }
        .tint(Color.primary)
        .quickLookPreview($talk.preview)
        .sheet(item: $talk.sheet) { TalkSheet(talk: talk, sheet: $0) }
        .fullScreenCover(item: $talk.photo) { line in
            PhotoViewer(room: room, start: line, spots: talk.spots) { _ in } closed: { talk.photo = nil } picked: { talk.reply(to: $0) }
                .presentationBackground(.clear)
        }
        .presentationDetents([.medium, .large])
        .onChange(of: last, initial: true) { old, new in
            talk.tail = new
            if old != new { withAnimation { position.scrollTo(edge: .bottom) } }
        }
        // 元のメッセージが消えたら、閉じる
        .onChange(of: steps.isEmpty) { if steps.isEmpty { dismiss() } }
    }

    /// 同じメッセージへの、ほかの返信。押すと、その場に開く
    private func branch(_ step: Step) -> some View {
        let isOpen = opened.contains(step.id)
        return VStack(spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.28)) { if isOpen { opened.remove(step.id) } else { opened.insert(step.id) } } } label: {
                HStack(spacing: 5) {
                    Text("ほかの返信 \(step.branches.reduce(0) { $0 + $1.lines.count })件")
                    QIcon(name: "chevron-down", size: 15).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .font(.ui(.footnote, .medium))
                .foregroundStyle(Color.brand)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: step.row.isMine ? .trailing : .leading)
            .padding(.leading, step.row.isMine ? 0 : MessageRow.faceSize)
            if isOpen {
                VStack(spacing: 0) { ForEach(step.branches) { TalkRowView(row: $0, talk: talk) } }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Capsule().fill(Color.brand.opacity(0.35)).frame(width: 2.5) }
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
    }

    private func steps() -> [Step] {
        let lines = messages.map(Line.init).filter { !$0.isScheduled }
        let known = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard known[id] != nil else { return [] }
        let children = Dictionary(grouping: lines.filter { $0.replyID != nil }) { $0.replyID ?? "" }

        // 開いたメッセージから、元へさかのぼる
        var path = [id], seen: Set<String> = [id]
        while let parent = known[path[0]]?.replyID, known[parent] != nil, seen.insert(parent).inserted { path.insert(parent, at: 0) }
        // 下へは、いちばん新しい返信をたどる
        while let next = children[path[path.count - 1]]?.last, seen.insert(next.id).inserted { path.append(next.id) }

        /// その返信と、その先につながるすべて
        func whole(_ id: String) -> [Line] {
            guard let line = known[id], seen.insert(id).inserted else { return [] }
            return [line] + (children[id] ?? []).flatMap { whole($0.id) }
        }
        var branches: [String: [Line]] = [:]
        for id in path { branches[id] = (children[id] ?? []).flatMap { whole($0.id) } }

        func rows(_ lines: [Line]) -> [TalkRow] {
            TalkRow.make(lines, in: room.id).map { row in
                var row = row
                row.quote = nil
                row.trees = []
                return row
            }
        }
        // 一度に選んだ写真は、いっしょに並べる
        let main = path.compactMap { known[$0] }.flatMap { line in line.data.group == nil || line.kind != .image ? [line] : lines.filter { $0.rowID == line.rowID } }
        return rows(main).map { row in
            let rest = row.lines.flatMap { branches[$0.id] ?? [] }.sorted { ($0.seq, $0.sentAt) < ($1.seq, $1.sentAt) }
            return Step(row: row, branches: rest.isEmpty ? [] : rows(rest).map { row in
                var row = row
                row.day = nil
                return row
            })
        }
    }
}

/// 中に置いて、自分が入っているスクロールに長押しを付ける
private struct MenuFinder: UIViewRepresentable {
    let menu: BubbleMenu

    func makeUIView(context: Context) -> Finder { Finder(menu: menu) }
    func updateUIView(_ view: Finder, context: Context) {}

    final class Finder: UIView {
        private let menu: BubbleMenu

        init(menu: BubbleMenu) {
            self.menu = menu
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var parent = superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            if window != nil, let scroll = parent as? UIScrollView { menu.attach(to: scroll) }
        }
    }
}
