import SwiftData
import SwiftUI

@main
struct TalkuApp: App {
    private let container: ModelContainer

    init() {
        #if DEBUG
        if Demo.isOn {
            container = Demo.container()
            return
        }
        #endif
        container = Self.open()
        Store.shared.start(container.mainContext, file: Store.defaultFile)
    }

    /// 開けなければ作り直す。中身はサーバーから全部戻る
    private static func open() -> ModelContainer {
        if let container = try? ModelContainer(for: Room.self, Message.self) { return container }
        let url = ModelConfiguration().url
        for end in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(at: URL(filePath: url.path(percentEncoded: false) + end)) }
        try? FileManager.default.removeItem(at: Store.defaultFile)
        do {
            return try ModelContainer(for: Room.self, Message.self)
        } catch {
            fatalError("データを開けませんでした: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // ツールバーのアイコンは黒(ダークでは白)。中身は内側でブランドカラーに戻す
                .tint(Color.primary)
                .environment(\.locale, Locale(identifier: "ja_JP"))
        }
        .modelContainer(container)
    }
}

/// ルームの重なりを TabView の外側に置く。ルームがタブバーごと上に重なり、タブバーは下の画面に残る
struct RootView: View {
    private let store = Store.shared
    @Environment(\.scenePhase) private var phase
    private enum Place: Hashable { case home, album, search }

    @State private var place = Place.home
    /// 重ねて開いているルーム
    @State private var path: [String] = []
    @State private var invited = ""
    @State private var isShowingDates = false
    @State private var note = NoteStage()

    var body: some View {
        Group {
            if store.isOn {
                NavigationStack(path: $path) {
                    Island {
                        TabView(selection: $place) {
                            Tab("ホーム", image: place == .home ? "q-message-fill" : "q-message", value: Place.home) {
                                page {
                                    HomeScreen(isShowingDates: $isShowingDates, note: note) { room in Task { await open(room) } }
                                        .ignoresSafeArea(.keyboard)
                                }
                            }
                            Tab("アルバム", image: place == .album ? "q-image-2-fill" : "q-image-2", value: Place.album) { page { AlbumScreen() } }
                            Tab("検索", image: "q-search", value: Place.search, role: .search) { page { SearchScreen() } }
                        }
                        .tabViewSearchActivation(.searchTabSelection)
                        // 選んでいるタブだけテーマの色。中のツールバーは、page で黒に戻す
                        .tint(Color.brand)
                    }
                    .ignoresSafeArea()
                    // ツールバーは、タブごとの画面が自分で持つ
                    .toolbarVisibility(.hidden, for: .navigationBar)
                    .navigationDestination(for: String.self) { RoomDestination(id: $0).id($0) }
                }
                .accessibilityHidden(note.isOpen)
                .overlay { if note.isOpen { NoteComposer(stage: note) } }
            } else {
                StartScreen(code: $invited)
            }
        }
        .alert(store.notice ?? "", isPresented: Binding { store.notice != nil } set: { if !$0 { store.notice = nil } }) {
            Button("OK") {}
        }
        .environment(\.font, Look.shared.font == .system ? nil : .ui(.body))
        // 選んであるフォントが端末になければ、受け取っておく
        .task(id: phase) { if phase == .active, await Fonts.shared.get(Look.shared.font) { Look.shared.apply() } }
        // 文の中の「@ルーム名」を押したときは、アプリの外へ出ずに移る
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "talku" else { return .systemAction }
            openURL(url)
            return .handled
        })
        .onOpenURL(perform: openURL)
        .onChange(of: phase, initial: true) {
            switch phase {
            case .active:
                Look.shared.apply()
                store.connect()
                Gate.shared.enter()
            case .background:
                leave()
                Gate.shared.leave()
            default: Gate.shared.cover()
            }
        }
        .onAppear { Rooms.open = { id in if let room = store.room(id) { Task { await move(to: room) } } } }
        .onChange(of: store.isOn) { if !store.isOn { goHome() } }
        .task {
            // 最初の画面が落ち着いてから
            try? await Task.sleep(for: .milliseconds(700))
            BubbleMenu.warmUp()
        }
    }

    private func page(@ViewBuilder content: () -> some View) -> some View {
        NavigationStack { content() }.tint(Color.primary)
    }

    private func goHome() {
        path = []
        place = .home
    }

    private func open(_ room: Room) async {
        guard path.last != room.id, await Guard.shared.open(room) else { return }
        place = .home
        path = [room.id]
    }

    /// 別のルームへ移る。「戻る」で元のルームに帰れるように、上に重ねる
    private func move(to room: Room) async {
        guard path.last != room.id, await Guard.shared.open(room) else { return }
        if let index = path.firstIndex(of: room.id) { path.removeSubrange((index + 1)...) } else { path.append(room.id) }
    }

    private func openURL(_ url: URL) {
        guard url.scheme == "talku" else { return }
        switch url.host() {
        case "join":
            guard let code = Store.inviteCode(from: url.path()) else { return }
            if store.isOn { store.notice = "もう紐付いています。" } else { invited = code }
        case "room":
            let id = url.lastPathComponent
            Task {
                if store.room(id) == nil { await store.sync() }
                if let room = store.room(id) { await path.isEmpty ? open(room) : move(to: room) }
            }
        case "dates":
            goHome()
            isShowingDates = store.isOn
        default: goHome()
        }
    }

    private func leave() {
        store.disconnect()
        if path.contains(where: { store.room($0)?.isLocked == true }) { path = [] }
        Guard.shared.closeAll()
        // 送りかけのものを、止められる前に送り切る
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            await store.sync()
            UIApplication.shared.endBackgroundTask(task)
        }
    }
}

/// IDからルームを探して出す。相手が消したら一覧に戻る
private struct RoomDestination: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var rooms: [Room]

    init(id: String) { _rooms = Query(filter: #Predicate<Room> { $0.id == id }) }

    var body: some View {
        if let room = rooms.first {
            RoomScreen(room: room)
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }
}
