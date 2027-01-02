import QuickLook
import SwiftData
import SwiftUI

/// 一覧に出すメッセージ1件。押すと、トークのその場所へ飛ぶ
private struct LineButton: View {
    let line: Line
    /// 開いているルーム。なければ、ルームの名前も出す
    let talk: Talk?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button {
            if let talk {
                talk.jump = line.id
                dismiss()
            } else {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                Rooms.go(to: line)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Face(person: Store.shared.people[line.authorID], size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(Store.shared.people[line.authorID]?.name ?? "").font(.ui(.subheadline, .semibold))
                        if talk == nil, let room = Store.shared.room(line.roomID) { Text("@\(room.name)").font(.ui(.caption)).foregroundStyle(.secondary) }
                        Spacer()
                        Text(line.sentAt.fullLabel).font(.ui(.caption)).foregroundStyle(.secondary).fixedSize()
                    }
                    .lineLimit(1)
                    Text(line.summary).font(.ui(.body)).lineLimit(3).multilineTextAlignment(.leading)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }
}

private struct SheetFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { CloseButton { dismiss() } }
        }
        .tint(Color.primary)
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.page)
    }
}

/// ピン留めや「あとで返信」の一覧
struct LineSheet: View {
    let talk: Talk
    let title: String
    let matches: (Message) -> Bool
    @State private var lines: [Line]?

    var body: some View {
        SheetFrame(title: title) {
            List(lines ?? []) { line in
                LineButton(line: line, talk: talk)
                    .listRowSeparator(line.id == lines?.first?.id ? .hidden : .automatic, edges: .top)
            }
                .overlay { if lines?.isEmpty == true { ContentUnavailableView { Text("まだありません") } } }
        }
        .onAppear { lines = Store.shared.lines(in: talk.room, matches) }
    }
}

/// ルームで送った写真とファイル
struct FilesSheet: View {
    let talk: Talk
    @State private var lines: [Line] = []
    @State private var isShowingFiles = false
    @State private var preview: URL?
    @State private var photo: Line?
    @State private var spots = Spots(radius: 0, pixel: 400)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let shown = lines.filter { ($0.kind == .file) == isShowingFiles }
        SheetFrame(title: "写真とファイル") {
            VStack(spacing: 12) {
                Picker("種類", selection: $isShowingFiles) {
                    Text("写真").tag(false)
                    Text("ファイル").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
                if isShowingFiles {
                    List(shown) { line in
                        FileRow(line: line) { open(line) }
                    }
                } else {
                    ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                            ForEach(shown) { line in
                                Color.clear
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        GeometryReader { geo in
                                            PhotoTile(line: line, spots: spots, size: geo.size) { withoutAnimation { photo = line } }
                                        }
                                    }
                            }
                        }
                    }
                    .onChange(of: spots.hidden) { if let id = spots.hidden { proxy.scrollTo(id) } }
                    }
                }
            }
            .overlay { if shown.isEmpty { ContentUnavailableView { Text("まだありません") } } }
        }
        .quickLookPreview($preview)
        .fullScreenCover(item: $photo) { line in
            PhotoViewer(room: talk.room, start: line, spots: spots) { _ in } closed: { photo = nil } picked: { line in
                dismiss()
                talk.reply(to: line)
            }
            .presentationBackground(.clear)
        }
        .onAppear { lines = Store.shared.lines(in: talk.room) { $0.kind == .image || $0.kind == .file } }
    }

    private func open(_ line: Line) { Task { preview = await Talk.copy(line) } }
}

private struct FileRow: View {
    let line: Line
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                QIcon(name: "file", style: .fill, size: 26).foregroundStyle(Color.brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.data.name ?? "ファイル").font(.ui(.body)).lineLimit(2)
                    Text(line.sentAt.fullLabel).font(.ui(.caption)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }
}

/// ルームの中の検索
struct SearchSheet: View {
    let talk: Talk
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        SheetFrame(title: "検索") {
            SearchList(talk: talk, text: text) {
                HStack(spacing: 10) {
                    QIcon(name: "search-2", size: 20).foregroundStyle(.secondary)
                    TextField("メッセージを検索", text: $text)
                        .font(.ui(.body))
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($isFocused)
                        .tint(Color.brand)
                }
                .padding(.horizontal, 16)
                .frame(height: 46)
                .background(Color.primary.opacity(0.07), in: .capsule)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        .onAppear { isFocused = true }
    }
}

/// 全部のルームからの検索。入力欄はタブバーの所に出る
struct SearchScreen: View {
    @State private var text = ""

    var body: some View {
        SearchList(talk: nil, text: text) {}
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.page)
            .navigationTitle("検索")
            .toolbarTitleDisplayMode(.inline)
            .searchable(text: $text, prompt: "メッセージを検索")
            .autocorrectionDisabled()
            .modifier(Shielded())
    }
}

/// 見つかったもの。talk がなければ、全部のルームから探す
private struct SearchList<Header: View>: View {
    let talk: Talk?
    let text: String
    @ViewBuilder let header: Header

    @Query private var rooms: [Room]
    @State private var found: [Line] = []
    @State private var all: [(key: String, line: Line)] = []

    var body: some View {
        List {
            header
            ForEach(found) { line in
                LineButton(line: line, talk: talk).listRowSeparator(line.id == found.first?.id ? .hidden : .automatic, edges: .top)
            }
            if found.isEmpty, !text.isEmpty {
                Text("見つかりませんでした").font(.ui(.body)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            if talk == nil, !text.isEmpty { LockedRooms().listRowSeparator(.hidden).listRowBackground(Color.clear) }
        }
        .task(id: Guard.shared.mark(rooms)) {
            let lines = if let talk { Store.shared.lines(in: talk.room) { !$0.isScheduled } } else { await Store.shared.lines() }
            guard !Task.isCancelled else { return }
            // まだ開いていないものは、探しても出さない
            all = lines.filter { !$0.isSealed }.map { ($0.summary.searchKey, $0) }
            find()
        }
        .onChange(of: text) { find() }
    }

    private func find() {
        let words = text.searchKey.split(whereSeparator: \.isWhitespace)
        found = words.isEmpty ? [] : Array(all.lazy.filter { item in words.allSatisfy { item.key.contains($0) } }.map(\.line).prefix(200))
    }
}

/// トークの上に開くシート
struct TalkSheet: View {
    let talk: Talk
    let sheet: Talk.Sheet

    var body: some View {
        switch sheet {
        case .emoji(let line): EmojiSheet(selected: line.reactions[Store.shared.myID]) { if let emoji = $0 { talk.react(line, emoji) } }
        case .tree(let id): TreeSheet(room: talk.room, id: id)
        case .schedule(let line): ScheduleSheet(talk: talk, line: line)
        case .pins: LineSheet(talk: talk, title: "ピン留め") { $0.isPinned }
        case .laters: LineSheet(talk: talk, title: "あとで返信") { $0.laterBy == Store.shared.myID }
        case .media: FilesSheet(talk: talk)
        case .search: SearchSheet(talk: talk)
        case .backdrop: BackdropSheet(room: talk.room)
        case .place: PlaceSheet { talk.post(.location, data: $0) }
        }
    }
}
