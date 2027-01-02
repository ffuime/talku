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
    /// 新しい順
    @Query private var latest: [Message]
    @State private var pin = DayPin()
    @State private var position = ScrollPosition(idType: String.self, edge: .bottom)
    @State private var isAway = false
    @State private var isEditing = false
    @State private var isDeleting = false
    @State private var isHiding = false
    /// ここから下は、先に全部並べておく。高さがはじめから決まるので、開いたときも、下で動かしたときも跳ねない
    @State private var split: String?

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

        scroller(rows, lines, newest)
        .overlay(alignment: .top) { DayBadge(pin: pin) }
        .background { BackdropView(id: Backdrop.chosen(room.id)).ignoresSafeArea() }
        .overlay(alignment: .bottom) { Fade(dock: talk.dock, room: room.id) }
        .overlay(alignment: .bottom) { StickerDock(talk: talk) }
        .overlay(alignment: .bottom) {
            bottom(lines)
        }
        .background { KeyboardProbe(dock: talk.dock).ignoresSafeArea() }
        // キーボードが出ても、余白は変えない。高さは Dock が見ていて、中身をそのまま持ち上げる
        .ignoresSafeArea(.keyboard)
        .navigationTitle(room.name)
        .toolbarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar { toolbar }
        .overlay { if room.isLocked, phase != .active { cover } }
        .quickLookPreview($talk.preview)
        .sheet(item: $talk.sheet) { TalkSheet(talk: talk, sheet: $0) }
        .sheet(isPresented: $isEditing) { RoomEditor(room: room) }
        .alert("「\(room.name)」を削除しますか？", isPresented: $isDeleting) {
            Button("削除", role: .destructive) {
                Rooms.close(room.id)
                store.delete([room])
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("トークは2人ともから消えます。元に戻せません。")
        }
        .onChange(of: "\(phase == .active) \(newest?.id ?? "")") { if phase == .active, store.isViewing(room.id) { store.read(room) } }
        .onAppear {
            store.view(room.id)
            if phase == .active { store.read(room) }
            if split == nil { split = rows.suffix(Self.ready).first?.id }
            if let id = Rooms.take(room.id) {
                Task {
                    // 画面が移り終わってから飛ぶ
                    try? await Task.sleep(for: .milliseconds(450))
                    talk.jump = id
                }
            }
        }
        .onDisappear {
            store.unview(room.id)
            Voice.shared.stop()
        }
    }

    private func scroller(_ rows: [TalkRow], _ lines: [Line], _ newest: Line?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                talkRows(rows)
                    .padding(.top, 10)
                    .padding(.bottom, Dock.base + 6)
                    .background(alignment: .bottom) { ScrollFinder(talk: talk).frame(height: 1) }
                    .modifier(Lift(dock: talk.dock, addsBar: true))
            }
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            // ルーム名に、流れてきた文字が重ならないようにする
            .scrollEdgeEffectStyle(.hard, for: .top)
            .scrollEdgeEffectHidden(true, for: .bottom)
            .onTapGesture { talk.hideStickers() }
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentSize.height - geo.contentOffset.y - geo.containerSize.height > geo.contentInsets.top + 160
            } action: { _, value in
                withAnimation { isAway = value }
            }
            .onChange(of: newest?.id) {
                // 上のほうを読んでいるときは動かさない。自分が送ったときは下まで行く
                if !isAway || newest?.authorID == store.myID { goDown() }
            }
            .onChange(of: store.typingRoom) { if store.typingRoom == room.id, !isAway { goDown() } }
            .onChange(of: lines.count(where: \.isScheduled)) { old, new in
                if new > old { goDown() }
            }
            .onChange(of: talk.jump) { if let id = talk.jump { jump(to: id, proxy) } }
            .fullScreenCover(item: $talk.photo) { line in
                PhotoViewer(room: room, start: line, spots: talk.spots) { follow($0, proxy) } closed: { talk.photo = nil } picked: { talk.reply(to: $0) }
                    .presentationBackground(.clear)
            }
        }
    }

    private func bottom(_ lines: [Line]) -> some View {
        VStack(spacing: 0) {
            if isAway { bottomButton }
            MentionList(talk: talk).padding(.bottom, 2)
            Group { if talk.selection != nil { selectionBar(lines) } else { InputBar(talk: talk) } }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    withAnimation(.snappy(duration: 0.22)) { talk.dock.bar = height }
                }
        }
        .modifier(Lift(dock: talk.dock))
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { Rooms.close(room.id) } label: { Label("戻る", systemImage: "chevron.backward") }
        }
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
                        Button { talk.sheet = .backdrop } label: { Label("背景", image: "q-palette") }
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

    /// アプリの切り替え画面に、ロックしたルームの中身を出さない
    private var cover: some View {
        Color.page
            .overlay { QIcon(name: "lock-4", style: .fill, size: 44).foregroundStyle(.tertiary) }
            .ignoresSafeArea()
    }

    private static let ready = 40

    @ViewBuilder private func talkRows(_ rows: [TalkRow]) -> some View {
        let start = rows.firstIndex { $0.id == split } ?? max(0, rows.count - Self.ready)
        VStack(spacing: 0) {
            LazyVStack(spacing: 0) {
                if latest.count >= limit {
                    ProgressView().padding(20).onAppear { load(nil) }
                }
                ForEach(rows[..<start]) { TalkRowView(row: $0, talk: talk, pin: pin).padding(.horizontal, 10) }
            }
            VStack(spacing: 0) {
                ForEach(rows[start...]) { row in
                    TalkRowView(row: row, talk: talk, pin: pin).padding(.horizontal, 10)
                        .transition(talk.launch?.id == row.last.id ? AnyTransition.identity : AnyTransition.opacity)
                }
                if store.typingRoom == room.id {
                    TypingRow().padding(.horizontal, 10).padding(.top, 14).transition(.scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
                }
            }
        }
    }

    private func goDown() { talk.dock.glide() }

    /// 大きく開いた写真をめくったら、トークもその写真の所まで送っておく
    private func follow(_ line: Line, _ proxy: ScrollViewProxy) {
        if let frame = talk.spots.frames[line.id], frame.minY > 120, frame.maxY < UIScreen.main.bounds.height - 110 { return }
        proxy.scrollTo(line.rowID, anchor: .center)
    }

    /// 離れた所にあるときは、そこまで読み込んでから動く
    private func jump(to id: String, _ proxy: ScrollViewProxy) {
        talk.jump = nil
        talk.dock.isSettling = false
        talk.dock.stopGliding()
        guard let message = store.message(id) else { return }
        let depth = store.depth(of: message), row = Line(message).rowID
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        talk.hideStickers()
        if depth > limit - 20 { load(depth + 40) }
        Task {
            if depth > limit - 20 { try? await Task.sleep(for: .milliseconds(150)) }
            withAnimation { proxy.scrollTo(row, anchor: .center) }
            try? await Task.sleep(for: .milliseconds(350))
            // 途中の行の高さが決まった分を合わせ直す
            withAnimation(.snappy(duration: 0.25)) {
                proxy.scrollTo(row, anchor: .center)
                talk.flash = id
            }
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation { if talk.flash == id { talk.flash = nil } }
        }
    }

    private var bottomButton: some View {
        Button(action: goDown) {
            QIcon(name: "chevron-down", size: 24)
                .frame(width: 46, height: 46)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .springGlass(in: .circle, isStill: talk.isStamping)
        .accessibilityLabel("いちばん下へ")
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 14)
        .padding(.bottom, 10)
        .transition(.scale.combined(with: .opacity))
    }

    // MARK: 選択

    private func selectionBar(_ lines: [Line]) -> some View {
        let chosen = lines.filter { talk.selection?.contains($0.id) == true }
        let texts = chosen.filter { $0.kind == .text && !$0.isSealed }.map(\.text)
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

/// 入力欄の下から出てくる、スタンプの画面
private struct StickerDock: View {
    let talk: Talk

    var body: some View {
        let dock = talk.dock
        if dock.showsPanel, talk.selection == nil {
            StickerPanel(talk: talk)
                .frame(height: dock.panelHeight)
                .background(Color.page.ignoresSafeArea())
                .modifier(PanelShift(dock: dock))
        }
    }
}

/// 入力欄の後ろで、流れてくる文字をだんだん隠す
private struct Fade: View {
    let dock: Dock
    let room: String

    var body: some View {
        if let color = Backdrop.fade(room) {
            VStack(spacing: 0) {
                LinearGradient(colors: [color.opacity(0), color.opacity(0.9)], startPoint: .top, endPoint: .bottom).frame(height: 66)
                color.opacity(0.9).frame(height: 700)
            }
            .offset(y: 752 - dock.lift - dock.bar)
            .allowsHitTesting(false)
        }
    }
}
