import SwiftData
import SwiftUI

struct HomeScreen: View {
    @Binding var isShowingDates: Bool
    let note: NoteStage
    let open: (Room) -> Void

    private let store = Store.shared
    @Query private var rooms: [Room]
    @State private var isShowingSettings = false
    @State private var isSearching = false
    @State private var isShowingAlbum = false
    @State private var isInviting = false
    @State private var editor: Editor?
    @State private var deleting: [Room] = []
    /// 払いきって、端まで動いて消えている行。確認をやめたら戻す
    @State private var awayID: String?
    /// 選択しているルーム。nil なら選択していない
    @State private var selection: Set<String>?

    private enum Editor: Identifiable {
        case new, edit(Room)

        var id: String {
            switch self {
            case .new: "new"
            case .edit(let room): room.id
            }
        }
        var room: Room? { if case .edit(let room) = self { room } else { nil } }
    }

    var body: some View {
        let shown = Room.sorted(rooms.filter { !$0.isHidden && $0.id != awayID })
        List {
            Group {
                notes
                    .listRowInsets(EdgeInsets(top: 18, leading: 12, bottom: 14, trailing: 12))
                StatusChips()
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 28, trailing: 0))
                header
                    .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 4, trailing: 12))
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            ForEach(shown) { room in
                row(room)
                    .listRowSeparator(room.id == shown.first?.id ? .hidden : .automatic, edges: .top)
                    .listRowInsets(EdgeInsets(top: 9, leading: 20, bottom: 9, trailing: 16))
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.page)
        .animation(.default, value: shown.map(\.id))
        .animation(.default, value: selection)
        .refreshable { await store.sync() }
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { isSearching = true } label: { Label("検索", image: "q-search-2") }
                Button { isShowingAlbum = true } label: { Label("アルバム", image: "q-images") }
                Button { isShowingDates = true } label: { Label("記念日", image: "q-calendar-heart") }
                Button { isShowingSettings = true } label: { Label("設定", image: "q-settings") }
            }
        }
        .safeAreaBar(edge: .bottom) { if let selection { actions(shown.filter { selection.contains($0.id) }) } }
        .sheet(isPresented: $isShowingSettings) { SettingsScreen() }
        .sheet(isPresented: $isShowingDates) { DatesScreen() }
        .sheet(isPresented: $isSearching, onDismiss: Rooms.depart) { SearchSheet() }
        .sheet(isPresented: $isShowingAlbum, onDismiss: Rooms.depart) { AlbumSheet() }
        .sheet(isPresented: $isInviting) { InviteSheet() }
        .sheet(item: $editor) { RoomEditor(room: $0.room) }
        .alert(deleting.count > 1 ? "\(deleting.count)個のルームを削除しますか？" : "「\(deleting.first?.name ?? "")」を削除しますか？",
               isPresented: Binding { !deleting.isEmpty } set: { if !$0 { deleting = [] } }, presenting: deleting) { targets in
            Button("削除", role: .destructive) {
                withAnimation {
                    store.delete(targets)
                    selection = nil
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text("トークは2人ともから消えます。元に戻せません。")
        }
        .onChange(of: deleting.isEmpty) {
            guard deleting.isEmpty, awayID != nil else { return }
            Task {
                // 削除が先に反映されるのを待つ。やめたときだけ、行が戻って見える
                try? await Task.sleep(for: .milliseconds(80))
                withAnimation { awayID = nil }
            }
        }
    }

    // MARK: つぶやき

    private var notes: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button { note.open() } label: {
                // 書く画面が開いているあいだは、そちらへ動いていったように見せる
                NoteColumn(person: store.me, placeholder: NoteComposer.placeholder, name: store.me?.name ?? "", isAway: note.isOpen) { note.face = $0 }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label(store.me, empty: "つぶやく"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("my-note")

            if let partner = store.partner, partner.gone != true {
                NoteColumn(person: partner, name: partner.name)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label(partner, empty: partner.name))
                    .accessibilityIdentifier("partner-note")
            } else {
                Button { isInviting = true } label: {
                    NoteColumn(person: store.partner, name: "招待する")
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("招待する")
            }
        }
    }

    private func label(_ person: Person?, empty: String) -> String {
        guard let person else { return empty }
        let note = person.note.flatMap { $0.end > Date() ? [$0.emoji, $0.text].compactMap { $0 }.joined(separator: " ") : nil }
        return [note.map { "\(person.name)「\($0)」" } ?? empty, person.status?.title].compactMap { $0 }.joined(separator: "、")
    }

    // MARK: トークルーム

    private var header: some View {
        HStack(spacing: 2) {
            Text("トークルーム").font(.ui(.title2, .bold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if selection == nil {
                headerButton("選択", icon: "cursor") { selection = [] }
                headerButton("新規ルーム作成", icon: "plus") { editor = .new }
            } else {
                headerButton("選択を終える", icon: "check") { selection = nil }
            }
        }
    }

    private func headerButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            QIcon(name: icon, size: 24).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func row(_ room: Room) -> some View {
        let isSelected = selection?.contains(room.id) == true
        return Button {
            if selection == nil {
                open(room)
            } else if isSelected {
                selection?.remove(room.id)
            } else {
                selection?.insert(room.id)
            }
        } label: {
            HStack(spacing: 12) {
                if selection != nil {
                    Group {
                        if isSelected {
                            QIcon(name: "check-circle", style: .fill, size: 26).foregroundStyle(Color.brand)
                        } else {
                            Circle().strokeBorder(Color(.tertiaryLabel), lineWidth: 2).frame(width: 22, height: 22).frame(width: 26, height: 26)
                        }
                    }
                    .transition(.move(edge: .leading).combined(with: .opacity))
                }
                RoomRow(room: room)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .swipeActions(edge: .leading, allowsFullSwipe: room.unread > 0) {
            if selection == nil {
                if room.unread > 0 {
                    Button { withAnimation { store.read(room) } } label: { Label("既読", image: "q-mail-open-fill") }.tint(.cyan)
                }
                pinButton(room, style: "-fill").tint(.orange)
                Button { editor = .edit(room) } label: { Label("編集", image: "q-pencil-fill") }.tint(.indigo)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if selection == nil {
                // role が .destructive だと、払いきったときに行が端まで動いて消える
                Button(role: .destructive) {
                    awayID = room.id
                    deleting = [room]
                } label: {
                    Label("削除", image: "q-trash-fill")
                }
                .tint(.red)
                Button { withAnimation { store.setHidden([room], true) } } label: { Label("非表示", image: "q-eye-off-fill") }.tint(.gray)
            }
        }
        .background { RoomPeek(room: room, isOn: selection == nil) { menu(room) } open: { open(room) } }
    }

    private func pinButton(_ room: Room, style: String = "") -> some View {
        Button { withAnimation { store.setPinned([room], !room.isPinned) } } label: {
            room.isPinned ? Label("ピン留めを外す", image: "q-pin-off\(style)") : Label("ピン留め", image: "q-pin\(style)")
        }
    }

    private func menu(_ room: Room) -> UIMenu {
        func item(_ title: String, _ icon: String, isRed: Bool = false, run: @escaping () -> Void) -> UIAction {
            UIAction(title: title, image: UIImage(named: "q-\(icon)"), attributes: isRed ? .destructive : []) { _ in withAnimation { run() } }
        }
        var items: [UIMenuElement] = []
        if room.unread > 0 { items.append(item("既読", "mail-open") { store.read(room) }) }
        items.append(item(room.isPinned ? "ピン留めを外す" : "ピン留め", room.isPinned ? "pin-off" : "pin") { store.setPinned([room], !room.isPinned) })
        items.append(item("編集", "pencil") { editor = .edit(room) })
        items.append(item(room.isLocked ? "ロックを外す" : "ロック", room.isLocked ? "unlock" : "lock-4") { LockButton.toggle(room) })
        items.append(item(room.isMuted ? "通知ON" : "通知OFF", room.isMuted ? "bell-2" : "bell-off") { store.setMuted(room, !room.isMuted) })
        items.append(item("非表示", "eye-off") { store.setHidden([room], true) })
        return UIMenu(children: [UIMenu(options: .displayInline, children: items),
                                 UIMenu(options: .displayInline, children: [item("削除", "trash", isRed: true) { deleting = [room] }])])
    }

    private func actions(_ targets: [Room]) -> some View {
        let isPinned = !targets.isEmpty && targets.allSatisfy(\.isPinned)
        return HStack(spacing: 0) {
            action("既読", icon: "mail-open") { targets.forEach(store.read) }
            action(isPinned ? "ピン留めを外す" : "ピン留め", icon: isPinned ? "pin-off" : "pin") { store.setPinned(targets, !isPinned) }
            action("非表示", icon: "eye-off") { store.setHidden(targets, true) }
            action("削除", icon: "trash", color: .red, ends: false) { deleting = targets }
        }
        .padding(.horizontal, 10)
        .glassEffect(.regular, in: .capsule)
        .disabled(targets.isEmpty)
        .padding(.horizontal, 24)
        .padding(.bottom, 6)
    }

    private func action(_ title: String, icon: String, color: Color = .primary, ends: Bool = true, run: @escaping () -> Void) -> some View {
        Button {
            withAnimation {
                run()
                if ends { selection = nil }
            }
        } label: {
            QIcon(name: icon, size: 24)
                .foregroundStyle(selection?.isEmpty == false ? color : Color(.tertiaryLabel))
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// ロックを掛ける・外す。外すときは認証がいる
struct LockButton: View {
    let room: Room

    var body: some View {
        Button {
            Self.toggle(room)
        } label: {
            room.isLocked ? Label("ロックを外す", image: "q-unlock") : Label("ロック", image: "q-lock-4")
        }
    }

    static func toggle(_ room: Room) {
        Task {
            if room.isLocked, await !Guard.shared.pass("「\(room.name)」のロックを外します") { return }
            if !room.isLocked, await !Guard.shared.prepare() { return }
            withAnimation { Store.shared.setLocked(room, !room.isLocked) }
        }
    }
}

struct MuteButton: View {
    let room: Room

    var body: some View {
        Button { withAnimation { Store.shared.setMuted(room, !room.isMuted) } } label: {
            room.isMuted ? Label("通知ON", image: "q-bell-2") : Label("通知OFF", image: "q-bell-off")
        }
    }
}

struct RoomRow: View {
    let room: Room

    var body: some View {
        HStack(spacing: 14) {
            RoomIcon(icon: room.icon, tint: room.tint, size: 50)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(room.name).font(.ui(size: 18, .semibold)).lineLimit(1)
                    if room.isLocked {
                        QIcon(name: "lock-4", style: .fill, size: 15)
                            .foregroundStyle(.tertiary)
                            .accessibilityElement()
                            .accessibilityLabel("ロック中")
                    }
                }
                if !room.isLocked, let text = room.lastText {
                    Text(text.split(whereSeparator: \.isNewline).joined(separator: " "))
                        .font(.ui(size: 14))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 4) {
                    if room.isPinned { mark("pin", label: "ピン留め") }
                    if room.isMuted { mark("bell-off", label: "通知OFF") }
                    if room.lastText != nil { Text(room.updatedAt.listLabel).font(.ui(.caption)).foregroundStyle(.secondary) }
                }
                HStack(spacing: 5) {
                    if room.laters > 0 {
                        HStack(spacing: 3) {
                            QIcon(name: "bookmark", style: .fill, size: 11)
                            Text("\(room.laters)").font(.ui(.caption, .semibold).monospacedDigit())
                        }
                        .foregroundStyle(Color.brand)
                        .padding(.horizontal, 7)
                        .frame(minHeight: 21)
                        .background(Color.brand.opacity(0.14), in: .capsule)
                        .accessibilityElement()
                        .accessibilityLabel("あとで返信\(room.laters)件")
                        .transition(.scale.combined(with: .opacity))
                    }
                    if room.unread > 0 {
                        Text(room.unread > 99 ? "99+" : "\(room.unread)")
                            .font(.ui(.caption, .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 21, minHeight: 21)
                            .background(Color.brandFill, in: .capsule)
                            .accessibilityLabel("未読\(room.unread)件")
                    }
                }
            }
        }
    }

    private func mark(_ icon: String, label: String) -> some View {
        QIcon(name: icon, style: .fill, size: 13).foregroundStyle(.tertiary).accessibilityElement().accessibilityLabel(label)
    }
}

extension Date {
    private static let japanese = Locale(identifier: "ja_JP")

    /// 一覧に出す時刻。今日なら時刻、昨日なら「昨日」、それより前は日付
    var listLabel: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return timeLabel }
        if calendar.isDateInYesterday(self) { return "昨日" }
        return formatted(.dateTime.month(.defaultDigits).day().locale(Self.japanese))
    }

    var timeLabel: String { formatted(.dateTime.hour().minute().locale(Self.japanese)) }

    /// 日付だけ。今年でなければ年も出す
    var dayOnlyLabel: String {
        let isThisYear = Calendar.current.isDate(self, equalTo: Date(), toGranularity: .year)
        let day = Date.FormatStyle.dateTime.month(.defaultDigits).day().locale(Self.japanese)
        return formatted(isThisYear ? day : day.year())
    }

    /// 年も付けた日付
    var fullDayLabel: String { formatted(.dateTime.year().month(.defaultDigits).day().locale(Self.japanese)) }

    /// 検索などの一覧に出す、日付と時刻
    var fullLabel: String { Calendar.current.isDateInToday(self) ? timeLabel : "\(dayOnlyLabel) \(timeLabel)" }

    /// トークの日付の区切り
    var dayLabel: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return "今日" }
        if calendar.isDateInYesterday(self) { return "昨日" }
        let isThisYear = calendar.isDate(self, equalTo: Date(), toGranularity: .year)
        let day = Date.FormatStyle.dateTime.month().day().weekday().locale(Self.japanese)
        return formatted(isThisYear ? day : day.year())
    }
}
