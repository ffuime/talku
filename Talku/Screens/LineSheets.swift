import QuickLook
import SwiftUI

/// 一覧に出すメッセージ1件。押すと、トークのその場所へ飛ぶ
private struct LineButton: View {
    let line: Line
    let talk: Talk
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button {
            dismiss()
            talk.jump = line.id
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Face(person: Store.shared.people[line.authorID], size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(Store.shared.people[line.authorID]?.name ?? "").font(.ui(.subheadline, .semibold))
                        Spacer()
                        Text(line.sentAt.fullLabel).font(.ui(.caption)).foregroundStyle(.secondary)
                    }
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
            PhotoViewer(room: talk.room, start: line, spots: spots) { _ in } closed: { photo = nil } reply: { line in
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

/// 返信のつながり。返信は、元のメッセージの下に字下げして並べる
struct TreeSheet: View {
    let talk: Talk
    let id: String
    @State private var items: [(line: Line, depth: Int)] = []

    var body: some View {
        SheetFrame(title: "返信ツリー") {
            List(items, id: \.line.id) { item in
                LineButton(line: item.line, talk: talk)
                    .padding(.leading, CGFloat(min(item.depth, 5)) * 22)
                    .listRowSeparator(.hidden)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        let lines = Store.shared.lines(in: talk.room) { _ in true }
        let known = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let children = Dictionary(grouping: lines.filter { $0.replyID != nil }) { $0.replyID ?? "" }
        var root = id, seen: Set<String> = [id]
        while let parent = known[root]?.replyID, known[parent] != nil, seen.insert(parent).inserted { root = parent }

        var found: [(line: Line, depth: Int)] = [], visited: Set<String> = []
        func visit(_ id: String, _ depth: Int) {
            guard let line = known[id], visited.insert(id).inserted else { return }
            found.append((line, depth))
            for child in (children[id] ?? []).sorted(by: { $0.seq < $1.seq }) { visit(child.id, depth + 1) }
        }
        visit(root, 0)
        items = found
    }
}

/// ルームの中の検索
struct SearchSheet: View {
    let talk: Talk
    @State private var text = ""
    @State private var found: [Line] = []
    @State private var all: [(key: String, line: Line)] = []
    @FocusState private var isFocused: Bool

    var body: some View {
        SheetFrame(title: "検索") {
            List {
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
                ForEach(found) { LineButton(line: $0, talk: talk) }
                if found.isEmpty, !text.isEmpty {
                    Text("見つかりませんでした").font(.ui(.body)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                        .listRowSeparator(.hidden).listRowBackground(Color.clear)
                }
            }
        }
        .onAppear {
            all = Store.shared.lines(in: talk.room) { !$0.isScheduled }.map { ($0.summary.searchKey, $0) }
            isFocused = true
        }
        .onChange(of: text) {
            let words = text.searchKey.split(whereSeparator: \.isWhitespace)
            found = words.isEmpty ? [] : Array(all.lazy.filter { item in words.allSatisfy { item.key.contains($0) } }.map(\.line).prefix(200))
        }
    }
}
