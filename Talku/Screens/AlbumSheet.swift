import SwiftUI

/// 全部のルームの写真を、月ごとに並べる
struct AlbumSheet: View {
    private struct Month: Identifiable {
        let id: Date
        let lines: [Line]
    }

    /// 新しい順
    @State private var months: [Month]?
    @State private var photo: Line?
    @State private var spots = Spots(radius: 0, pixel: 400)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetFrame(title: "アルバム", detents: [.large]) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                        ForEach(months ?? []) { month in
                            Section {
                                ForEach(month.lines) { line in
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            GeometryReader { geo in
                                                PhotoTile(line: line, spots: spots, size: geo.size) { withoutAnimation { photo = line } }
                                            }
                                        }
                                }
                            } header: {
                                Text(month.id.monthLabel)
                                    .font(.ui(.title3, .bold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 20)
                                    .padding(.top, 18)
                                    .padding(.bottom, 8)
                                    .accessibilityAddTraits(.isHeader)
                            }
                        }
                    }
                    LockedRooms().padding(.vertical, 20)
                }
                .onChange(of: spots.hidden) { if let id = spots.hidden { proxy.scrollTo(id) } }
            }
            .overlay { if months?.isEmpty == true { ContentUnavailableView { Text("まだありません") } } }
        }
        .modifier(Shielded())
        .fullScreenCover(item: $photo) { line in
            PhotoViewer(photos: (months ?? []).flatMap(\.lines).reversed(), start: line, spots: spots, next: ("トークで見る", "message-dots")) { _ in
            } closed: { photo = nil } picked: { line in
                dismiss()
                Rooms.go(line.roomID, to: line.id)
            }
            .presentationBackground(.clear)
        }
        .task(id: Guard.shared.opened) {
            // アプリを離れてロックが掛かったら、ロックしたルームの写真も閉じる
            if let photo, Store.shared.room(photo.roomID).map(Guard.shared.isOpen) != true {
                self.photo = nil
                spots.hidden = nil
            }
            let lines = await Store.shared.lines(kind: .image)
            guard !Task.isCancelled else { return }
            let calendar = Calendar.current
            let groups = Dictionary(grouping: lines) { calendar.dateInterval(of: .month, for: $0.sentAt)?.start ?? $0.sentAt }
            withAnimation(months == nil ? nil : .default) { months = groups.map { Month(id: $0.key, lines: $0.value) }.sorted { $0.id > $1.id } }
        }
    }
}

/// ロックしたルームが出ていないとき、認証して一緒に出すボタン
struct LockedRooms: View {
    var body: some View {
        if Store.shared.rooms.contains(where: { !Guard.shared.isOpen($0) }) {
            TextButton("ロック中のルームも見る") { Task { await Guard.shared.openAll() } }
                .tint(Color.brand)
                .frame(maxWidth: .infinity)
        }
    }
}

/// ロックしたルームの中身が出ているかもしれないあいだ、アプリの切り替え画面では隠す
struct Shielded: ViewModifier {
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.overlay {
            if phase != .active, !Guard.shared.opened.isEmpty {
                Color.page.overlay { QIcon(name: "lock-4", style: .fill, size: 44).foregroundStyle(.tertiary) }.ignoresSafeArea()
            }
        }
    }
}

extension Date {
    /// 2027年1月、のような月
    var monthLabel: String { formatted(.dateTime.year().month(.defaultDigits).locale(Locale(identifier: "ja_JP"))) }
}
