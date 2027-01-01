import QuickLook
import SwiftData
import SwiftUI

struct RoomScreen: View {
    /// 一度に読み込む数。上まで戻ると増える
    private static let page = 120

    @State private var talk: Talk
    @State private var limit = RoomScreen.page

    init(room: Room) { _talk = State(initialValue: Talk(room: room)) }

    var body: some View {
        RoomTalk(talk: talk, limit: limit) { limit = max(limit, $0 ?? limit + Self.page) }
    }
}

private struct RoomTalk: View {
    @Bindable var talk: Talk
    let limit: Int
    /// 数を渡すと、そこまで読み込む
    let load: (Int?) -> Void

    private let store = Store.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    /// 新しい順
    @Query private var latest: [Message]
    @State private var position = ScrollPosition(idType: String.self, edge: .bottom)
    @State private var isAway = false
    /// いちばん下より、さらに下まで行っている
    @State private var isOver = false
    @State private var isMoving = false
    @State private var isEditing = false
    @State private var isDeleting = false
    @State private var isHiding = false

    private var room: Room { talk.room }

    init(talk: Talk, limit: Int, load: @escaping (Int?) -> Void) {
        self.talk = talk
        self.limit = limit
        self.load = load
        let id = talk.room.id
        var fetch = FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id },
                                             sortBy: [SortDescriptor(\.seq, order: .reverse), SortDescriptor(\.sentAt, order: .reverse)])
        fetch.fetchLimit = limit
        _latest = Query(fetch)
    }

    var body: some View {
        let lines = latest.reversed().map(Line.init)
        let known = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let replied = Set(lines.compactMap(\.replyID))
        let partnerLast = lines.last { $0.authorID != store.myID }?.seq ?? 0
        let newest = lines.last { !$0.isScheduled }

        ScrollView {
            LazyVStack(spacing: 0) {
                if latest.count >= limit {
                    ProgressView().padding(20).onAppear { load(nil) }
                }
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    row(line, after: index > 0 ? lines[index - 1] : nil, before: index + 1 < lines.count ? lines[index + 1] : nil,
                        quoted: line.replyID.flatMap { known[$0] }, hasTree: line.replyID != nil || replied.contains(line.id), partnerLast: partnerLast)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        // ルーム名に、流れてきた文字が重ならないようにする
        .scrollEdgeEffectStyle(.hard, for: .top)
        .background(Color.page)
        .onTapGesture { if talk.isStamping { withAnimation(.snappy(duration: 0.25)) { talk.isStamping = false } } }
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentSize.height - geo.contentOffset.y - geo.containerSize.height > geo.contentInsets.top + 160
        } action: { _, value in
            withAnimation { isAway = value }
        }
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentSize.height - geo.contentOffset.y - geo.containerSize.height < geo.contentInsets.top - 24
        } action: { _, value in
            isOver = value
        }
        .onScrollPhaseChange { _, phase in isMoving = phase != .idle }
        .task(id: isOver && !isMoving) {
            // キーボードなどの高さが変わったあとに、空白が残ることがある
            guard isOver, !isMoving, (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            withAnimation(.snappy(duration: 0.25)) { position.scrollTo(edge: .bottom) }
        }
        .onChange(of: newest?.id) {
            // 上のほうを読んでいるときは動かさない。自分が送ったときは下まで行く
            if !isAway || newest?.authorID == store.myID { withAnimation { position.scrollTo(edge: .bottom) } }
        }
        .onChange(of: lines.count(where: \.isScheduled)) { old, new in
            if new > old { withAnimation { position.scrollTo(edge: .bottom) } }
        }
        .onChange(of: talk.jump) { if let id = talk.jump { jump(to: id) } }
        .overlay(alignment: .bottomTrailing) { if isAway { bottomButton } }
        .safeAreaBar(edge: .bottom) {
            if talk.selection != nil { selectionBar(lines) } else { InputBar(talk: talk) }
        }
        .navigationTitle(room.name)
        .toolbarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar { toolbar }
        .overlay { if room.isLocked, phase != .active { cover } }
        .quickLookPreview($talk.preview)
        .sheet(item: $talk.sheet) { sheet($0) }
        .sheet(isPresented: $isEditing) { RoomEditor(room: room) }
        .alert("「\(room.name)」を削除しますか？", isPresented: $isDeleting) {
            Button("削除", role: .destructive) {
                dismiss()
                store.delete([room])
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("トークは2人ともから消えます。元に戻せません。")
        }
        .onChange(of: "\(phase == .active) \(newest?.id ?? "")", initial: true) { if phase == .active { store.read(room) } }
        .onAppear {
            store.view(room.id)
            // 行の高さは出してみるまで分からないので、並び終わってから、いちばん下に合わせ直す
            Task {
                for _ in 0..<3 {
                    try? await Task.sleep(for: .milliseconds(60))
                    if talk.jump == nil { position.scrollTo(edge: .bottom) }
                }
            }
        }
        .onDisappear {
            store.view(nil)
            Voice.shared.stop()
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            HStack(spacing: 6) {
                Text(room.name).font(.ui(.headline)).lineLimit(1)
                if room.isLocked { QIcon(name: "lock-4", style: .fill, size: 15).foregroundStyle(.tertiary) }
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(room.name)
            .accessibilityAddTraits(.isHeader)
        }
        .sharedBackgroundVisibility(.hidden)
        if talk.selection != nil {
            ToolbarItem(placement: .topBarTrailing) {
                Button { withAnimation { talk.selection = nil } } label: { Label("選択を終える", image: "q-close") }
            }
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { talk.sheet = .search } label: { Label("検索", image: "q-search-2") }
                Menu {
                    Section {
                        Button { talk.sheet = .pins } label: { Label("ピン留め", image: "q-pin") }
                        Button { talk.sheet = .laters } label: { Label("あとで返信", image: "q-bookmark") }
                        Button { talk.sheet = .media } label: { Label("写真とファイル", image: "q-images") }
                    }
                    Section {
                        Button { isEditing = true } label: { Label("編集", image: "q-pencil") }
                        LockButton(room: room)
                        MuteButton(room: room)
                    }
                    Section {
                        Button(role: .destructive) { isDeleting = true } label: { Label("削除", image: "q-trash") }.tint(.red)
                    }
                } label: {
                    Label("その他", image: "q-more-horizontal")
                }
            }
        }
    }

    @ViewBuilder private func sheet(_ sheet: Talk.Sheet) -> some View {
        switch sheet {
        case .emoji(let line): EmojiSheet(selected: line.reactions[store.myID]) { if let emoji = $0 { talk.react(line, emoji) } }
        case .tree(let id): TreeSheet(talk: talk, id: id)
        case .schedule(let line): ScheduleSheet(talk: talk, line: line)
        case .pins: LineSheet(talk: talk, title: "ピン留め") { $0.isPinned }
        case .laters: LineSheet(talk: talk, title: "あとで返信") { $0.laterBy == Store.shared.myID }
        case .media: FilesSheet(talk: talk)
        case .search: SearchSheet(talk: talk)
        case .place: PlaceSheet { talk.post(.location, data: $0) }
        }
    }

    /// アプリの切り替え画面に、ロックしたルームの中身を出さない
    private var cover: some View {
        Color.page
            .overlay { QIcon(name: "lock-4", style: .fill, size: 44).foregroundStyle(.tertiary) }
            .ignoresSafeArea()
    }

    private func row(_ line: Line, after previous: Line?, before next: Line?, quoted: Line?, hasTree: Bool, partnerLast: Int) -> some View {
        let calendar = Calendar.current
        func isTogether(_ a: Line, _ b: Line) -> Bool {
            a.authorID == b.authorID && a.isScheduled == b.isScheduled && (a.isScheduled || calendar.isDate(a.sentAt, inSameDayAs: b.sentAt))
        }
        let isNewDay = !line.isScheduled && (previous.map { !calendar.isDate($0.sentAt, inSameDayAs: line.sentAt) } ?? true)
        let isLast = next.map { !isTogether(line, $0) } ?? true
        let isMine = line.authorID == store.myID
        let partnerRead = store.partnerReads[room.id] ?? 0
        let isRead = isMine && line.isSent && line.seq <= partnerRead
        let time = line.sentAt.timeLabel
        // 同じ時刻が続くあいだは、最後にだけ出す。既読の境目では、途中でも出す
        let hidesTime = !isLast && next.map { $0.sentAt.timeLabel == time && (!$0.isSent || !isMine || ($0.seq <= partnerRead) == isRead) } ?? false
        let isFresh = Date().timeIntervalSince(line.sentAt) < 24 * 60 * 60
        let canUnsend = isMine && isFresh && line.seq > partnerLast && line.laterBy == nil && line.reactions.keys.allSatisfy { $0 == store.myID }

        return VStack(spacing: 0) {
            if isNewDay {
                Text(line.sentAt.dayLabel)
                    .font(.ui(.caption, .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 18)
                    .padding(.bottom, 10)
            }
            MessageRow(line: line, talk: talk, isMine: isMine, isLast: isLast, time: hidesTime ? nil : time, isRead: isRead,
                       quote: quote(line, quoted), hasTree: hasTree, canUnsend: canUnsend)
                .padding(.top, isNewDay || previous.map { isTogether($0, line) } == true ? 3 : 14)
        }
    }

    private func quote(_ line: Line, _ known: Line?) -> MessageRow.Quote? {
        guard let id = line.replyID else { return nil }
        guard let target = known ?? store.message(id).map(Line.init) else { return .init(id: nil, name: "返信", text: "消えたメッセージ") }
        return .init(id: id, name: store.people[target.authorID]?.name ?? "", text: target.summary)
    }

    /// 離れた所にあるときは、そこまで読み込んでから動く
    private func jump(to id: String) {
        talk.jump = nil
        guard let message = store.message(id) else { return }
        let depth = store.depth(of: message)
        if depth > limit - 20 { load(depth + 40) }
        Task {
            if depth > limit - 20 { try? await Task.sleep(for: .milliseconds(150)) }
            withAnimation { position.scrollTo(id: id, anchor: .center) }
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation { talk.flash = id }
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation { if talk.flash == id { talk.flash = nil } }
        }
    }

    private var bottomButton: some View {
        Button { withAnimation { position.scrollTo(edge: .bottom) } } label: {
            QIcon(name: "chevron-down", size: 24)
                .frame(width: 46, height: 46)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("いちばん下へ")
        .padding(.trailing, 14)
        .padding(.bottom, 10)
        .transition(.scale.combined(with: .opacity))
    }

    // MARK: 選択

    private func selectionBar(_ lines: [Line]) -> some View {
        let chosen = lines.filter { talk.selection?.contains($0.id) == true }
        let texts = chosen.filter { $0.kind == .text }.map(\.text)
        return HStack(spacing: 0) {
            barButton("コピー", "copy", isOn: !texts.isEmpty) {
                UIPasteboard.general.string = texts.joined(separator: "\n")
                withAnimation { talk.selection = nil }
            }
            Text("\(chosen.count)件").font(.ui(.headline).monospacedDigit()).contentTransition(.numericText())
            barButton("自分の画面から削除", "trash", color: .red, isOn: !chosen.isEmpty) { isHiding = true }
        }
        .padding(.horizontal, 10)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 40)
        .padding(.bottom, 6)
        .alert("\(chosen.count)件を自分の画面から削除しますか？", isPresented: $isHiding) {
            Button("削除", role: .destructive) {
                talk.hide(Set(chosen.map(\.id)))
                withAnimation { talk.selection = nil }
            }
            Button("キャンセル", role: .cancel) {}
        }
    }

    private func barButton(_ title: String, _ icon: String, color: Color = .primary, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            QIcon(name: icon, size: 24)
                .foregroundStyle(isOn ? color : Color(.tertiaryLabel))
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .accessibilityLabel(title)
    }
}
