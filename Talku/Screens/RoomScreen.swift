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
    @State private var height: CGFloat = 800
    @State private var isEditing = false
    @State private var isDeleting = false
    @State private var isHiding = false
    @AppStorage(StickerPanel.heightKey) private var keyboardHeight = 300.0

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
        let rows = TalkRow.make(lines, in: room.id)
        let newest = lines.last { !$0.isScheduled }

        ScrollView {
            LazyVStack(spacing: 0) {
                if latest.count >= limit {
                    ProgressView().padding(20).onAppear { load(nil) }
                }
                ForEach(rows) { TalkRowView(row: $0, talk: talk) }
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
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .background(Color.page)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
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
            if !isAway || newest?.authorID == store.myID { goDown() }
        }
        .onChange(of: lines.count(where: \.isScheduled)) { old, new in
            if new > old { goDown() }
        }
        .onChange(of: talk.jump) { if let id = talk.jump { jump(to: id) } }
        .overlay(alignment: .bottomTrailing) { if isAway { bottomButton } }
        .safeAreaBar(edge: .bottom) {
            if talk.selection != nil { selectionBar(lines) } else { InputBar(talk: talk) }
        }
        // 入力欄と同じ入れ物に置くと、スタンプを送った分だけ、ぼかしが吹き出しの上まで広がってしまう
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if talk.isStamping, talk.selection == nil {
                StickerPanel(talk: talk)
                    .frame(height: keyboardHeight)
                    .background(Color.page.ignoresSafeArea())
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .fullScreenCover(item: $talk.photo) { line in
            PhotoViewer(room: room, start: line, spots: talk.spots) { follow($0) } closed: { talk.photo = nil } reply: { talk.reply(to: $0) }
                .presentationBackground(.clear)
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

    /// いちばん下へ。シートやキーボードが閉じて高さが変わることがあるので、そのあとでもう一度合わせる
    private func goDown() {
        withAnimation { position.scrollTo(edge: .bottom) }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            if !isMoving, talk.jump == nil { withAnimation(.snappy(duration: 0.25)) { position.scrollTo(edge: .bottom) } }
        }
    }

    /// 大きく開いた写真をめくったら、トークもその写真の所まで送っておく
    private func follow(_ line: Line) {
        if let frame = talk.spots.frames[line.id], frame.minY > 120, frame.maxY < height - 20 { return }
        position.scrollTo(id: line.rowID, anchor: .center)
    }

    /// 離れた所にあるときは、そこまで読み込んでから動く
    private func jump(to id: String) {
        talk.jump = nil
        guard let message = store.message(id) else { return }
        let depth = store.depth(of: message), row = Line(message).rowID
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if depth > limit - 20 { load(depth + 40) }
        Task {
            if depth > limit - 20 { try? await Task.sleep(for: .milliseconds(150)) }
            withAnimation { position.scrollTo(id: row, anchor: .center) }
            try? await Task.sleep(for: .milliseconds(350))
            // キーボードが閉じて高さが変わったり、途中の行の高さが決まったりした分を合わせ直す
            withAnimation(.snappy(duration: 0.25)) {
                position.scrollTo(id: row, anchor: .center)
                talk.flash = id
            }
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
