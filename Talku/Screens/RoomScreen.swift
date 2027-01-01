import SwiftData
import SwiftUI

struct RoomScreen: View {
    let room: Room
    /// 一度に読み込む数。上まで戻ると増える
    private static let page = 120

    @State private var limit = RoomScreen.page

    var body: some View {
        RoomTalk(room: room, limit: limit) { limit += Self.page }
    }
}

private struct RoomTalk: View {
    let room: Room
    let limit: Int
    let loadMore: () -> Void

    private let store = Store.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    /// 新しい順
    @Query private var latest: [Message]
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isAway = false
    @State private var isEditing = false
    @State private var isDeleting = false
    @State private var text = ""
    @FocusState private var isFocused: Bool

    init(room: Room, limit: Int, loadMore: @escaping () -> Void) {
        self.room = room
        self.limit = limit
        self.loadMore = loadMore
        let id = room.id
        var fetch = FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id },
                                             sortBy: [SortDescriptor(\.seq, order: .reverse), SortDescriptor(\.sentAt, order: .reverse)])
        fetch.fetchLimit = limit
        _latest = Query(fetch)
    }

    var body: some View {
        let messages = Array(latest.reversed())
        ScrollView {
            LazyVStack(spacing: 0) {
                if latest.count >= limit {
                    ProgressView().padding(20).onAppear(perform: loadMore)
                }
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    line(message, after: index > 0 ? messages[index - 1] : nil, before: index + 1 < messages.count ? messages[index + 1] : nil)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentSize.height + geo.contentInsets.bottom - geo.contentOffset.y - geo.containerSize.height > 240
        } action: { _, value in
            withAnimation { isAway = value }
        }
        .onChange(of: latest.first?.id) {
            guard let message = latest.first else { return }
            // 上のほうを読んでいるときは動かさない。自分が送ったときは下まで行く
            if !isAway || message.authorID == store.myID { withAnimation { position.scrollTo(edge: .bottom) } }
        }
        .overlay(alignment: .bottomTrailing) { if isAway { bottomButton } }
        .safeAreaBar(edge: .bottom) { inputBar }
        .navigationTitle(room.name)
        .toolbarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 6) {
                    Text(room.name).font(.headline).lineLimit(1)
                    if room.isLocked { QIcon(name: "lock-4", style: .fill, size: 15).foregroundStyle(.tertiary) }
                }
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(room.name)
                .accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { isEditing = true } label: { Label("編集", image: "q-pencil") }
                    LockButton(room: room)
                    MuteButton(room: room)
                    Section {
                        Button(role: .destructive) { isDeleting = true } label: { Label("削除", image: "q-trash") }.tint(.red)
                    }
                } label: {
                    Label("その他", image: "q-more-horizontal")
                }
            }
        }
        .overlay { if room.isLocked, phase != .active { cover } }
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
        .onChange(of: "\(phase == .active) \(latest.first?.id ?? "")", initial: true) { if phase == .active { store.read(room) } }
        .onAppear { store.view(room.id) }
        .onDisappear { store.view(nil) }
    }

    /// アプリの切り替え画面に、ロックしたルームの中身を出さない
    private var cover: some View {
        Color(.systemBackground)
            .overlay { QIcon(name: "lock-4", style: .fill, size: 44).foregroundStyle(.tertiary) }
            .ignoresSafeArea()
    }

    @ViewBuilder private func line(_ message: Message, after previous: Message?, before next: Message?) -> some View {
        let calendar = Calendar.current
        let isNewDay = previous.map { !calendar.isDate($0.sentAt, inSameDayAs: message.sentAt) } ?? true
        let isLast = next.map { $0.authorID != message.authorID || !calendar.isDate($0.sentAt, inSameDayAs: message.sentAt) } ?? true
        let isMine = message.authorID == store.myID
        let isRead = isMine && !message.isWaiting && message.seq <= store.partnerReads[room.id] ?? 0
        let time = message.sentAt.timeLabel
        // 同じ時刻が続くあいだは、最後にだけ出す。既読の境目では、途中でも出す
        let hidesTime = !isLast && next.map { $0.sentAt.timeLabel == time && ($0.isWaiting || !isMine || ($0.seq <= store.partnerReads[room.id] ?? 0) == isRead) } ?? false

        if isNewDay {
            Text(message.sentAt.dayLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.top, 18)
                .padding(.bottom, 10)
        }
        MessageRow(message: message, person: isMine ? store.me : store.partner, isMine: isMine, isLast: isLast, time: hidesTime ? nil : time, isRead: isRead)
            .padding(.top, isNewDay || previous?.authorID == message.authorID ? 3 : 14)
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

    // MARK: 入力

    private var cleanText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 4) {
            TextField("メッセージ", text: $text, axis: .vertical)
                .lineLimit(1...7)
                .focused($isFocused)
                .padding(.leading, 18)
                .padding(.vertical, 14)
                .accessibilityIdentifier("message-text")
            if !cleanText.isEmpty {
                Button(action: send) {
                    QIcon(name: "send", style: .fill, size: 21)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Color.brandFill, in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("送信")
                .padding(5)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(minHeight: 50)
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 25))
        .tint(Color.brand)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .animation(.snappy(duration: 0.2), value: cleanText.isEmpty)
    }

    private func send() {
        let message = String(cleanText.prefix(4000))
        guard !message.isEmpty else { return }
        withAnimation { store.send(message, to: room) }
        text = ""
    }
}
