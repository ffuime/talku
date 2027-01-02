import OSLog
import PhotosUI
import SwiftUI

/// 自分で作った、スタンプの分け方。このiPhoneだけのもの
struct StickerBox: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var items: [String] = []
}

/// キーボードの代わりに出る、スタンプの一覧
struct StickerPanel: View {
    /// 並べる1つ。番号は、アップロードしたものが「u:番号」、Qicons が「q:名前」
    private enum Item: Identifiable {
        case mine(StickerItem), icon(name: String, tint: Tint)

        var id: String {
            switch self {
            case .mine(let item): "u:\(item.id)"
            case .icon(let name, _): "q:\(name)"
            }
        }
    }

    private static let liked = "liked", mine = "mine", icons = "icons"

    let talk: Talk

    private let store = Store.shared
    @Bindable private var prefs = Prefs.shared
    @State private var isAdding = false
    @State private var photo: PhotosPickerItem?
    @State private var deleting: StickerItem?
    /// 背景を抜いている途中
    @State private var isWorking = false
    @State private var naming: Naming?
    @State private var name = ""
    @State private var removing: StickerBox?

    /// 新しいカテゴリに入れるもの。box があれば、名前を変える
    private struct Naming { var item: String?, box: StickerBox? }

    private var all: [Item] { store.stickers.map(Item.mine) + IconCatalog.stickers.map { .icon(name: $0.icon, tint: $0.tint) } }

    /// 消したカテゴリが選ばれたままなら、Qicons に戻す
    private var tab: String {
        let chosen = prefs.values.stickerTab
        return [Self.liked, Self.mine, Self.icons].contains(chosen) || prefs.values.boxes.contains { $0.id == chosen } ? chosen : Self.icons
    }

    private var shown: [Item] {
        switch tab {
        case Self.mine: return store.stickers.map(Item.mine)
        case Self.icons: return IconCatalog.stickers.map { .icon(name: $0.icon, tint: $0.tint) }
        default:
            let ids = tab == Self.liked ? prefs.values.likedStickers : prefs.values.boxes.first { $0.id == tab }?.items ?? []
            let known = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return ids.compactMap { known[$0] }
        }
    }

    var body: some View {
        let shown = shown
        let _ = Logger(subsystem: "talku", category: "sticker").notice("panel \(tab, privacy: .public) \(prefs.values.likedStickers.count)")
        VStack(spacing: 0) {
            tabs.onAppear { Spy.shared.start() }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    if tab == Self.mine { addButton }
                    ForEach(shown) { cell($0) }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 26)
            }
            .id(tab)
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden(true, for: .all)
            .overlay(alignment: .top) { edge(.top) }
            .overlay(alignment: .bottom) { edge(.bottom) }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                }
            }
            .overlay { if shown.isEmpty, tab != Self.mine { Text("まだありません").font(.ui(.subheadline)).foregroundStyle(.secondary) } }
            .transition(.opacity)
        }
        .photosPicker(isPresented: $isAdding, selection: $photo, matching: .images)
        .onChange(of: photo) { add() }
        .alert("スタンプを削除しますか？", isPresented: $deleting.isPresent(), presenting: deleting) { item in
            Button("削除", role: .destructive) { store.deleteSticker(item) }
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text("2人ともの一覧から消えます。")
        }
        .alert(naming?.box == nil ? "新しいカテゴリ" : "名前を変更", isPresented: $naming.isPresent(), presenting: naming) { naming in
            TextField("名前", text: $name)
            Button("保存") { save(naming) }
            Button("キャンセル", role: .cancel) {}
        }
        .alert("「\(removing?.name ?? "")」を削除しますか？", isPresented: $removing.isPresent(), presenting: removing) { box in
            Button("削除", role: .destructive) { withAnimation { prefs.values.boxes.removeAll { $0.id == box.id } } }
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text("中のスタンプは消えません。")
        }
    }

    // MARK: 分け方

    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    chip("お気に入り", Self.liked)
                    chip("Qicons", Self.icons)
                    chip("アップロード", Self.mine)
                    ForEach(prefs.values.boxes) { box in
                        chip(box.name, box.id).contextMenu {
                            Button { ask(Naming(item: nil, box: box)) } label: { Label("名前を変更", image: "q-pencil") }
                            Button(role: .destructive) { removing = box } label: { Label("削除", image: "q-trash") }.tint(.red)
                        }
                    }
                    Button { ask(Naming()) } label: { QIcon(name: "folder-plus", size: 20).foregroundStyle(.secondary).frame(width: 42, height: 38).contentShape(.rect) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("カテゴリを追加")
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden(true, for: .all)
            .onChange(of: tab, initial: true) { withAnimation { proxy.scrollTo(tab) } }
        }
        .padding(.top, 6)
    }

    private func chip(_ title: String, _ id: String) -> some View {
        let isOn = tab == id
        return Button {
            Haptic.tick()
            withAnimation(.snappy(duration: 0.22)) { prefs.values.stickerTab = id }
        } label: {
            Text(title)
                .font(.ui(.subheadline, isOn ? .semibold : .medium))
                .foregroundStyle(isOn ? Color.primary : .secondary)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(Color.primary.opacity(isOn ? 0.09 : 0), in: .capsule)
                .frame(height: 38)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(id)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func edge(_ side: VerticalEdge) -> some View {
        Rectangle().fill(.ultraThinMaterial).frame(height: side == .top ? 22 : 34)
            .mask { LinearGradient(colors: [.black, .clear], startPoint: side == .top ? .top : .bottom, endPoint: side == .top ? .bottom : .top) }
            .allowsHitTesting(false)
    }

    // MARK: 中身

    private var addButton: some View {
        Button { isAdding = true } label: {
            QIcon(name: "plus", size: 28)
                .foregroundStyle(.secondary)
                .opacity(isWorking ? 0 : 1)
                .overlay { if isWorking { ProgressView() } }
                .frame(maxWidth: .infinity, minHeight: 78)
                .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 18))
        }
        .disabled(isWorking)
        .accessibilityLabel("スタンプを追加")
    }

    private func face(_ item: Item) -> some View {
        Group {
            switch item {
            case .mine(let sticker): StickerView(key: sticker.key)
            case .icon(let name, let tint): QIcon(name: name, style: .duotone, size: 54).foregroundStyle(tint.color)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 78)
        .contentShape(.rect)
    }

    private func tick(_ item: Item) { Logger(subsystem: "talku", category: "sticker").notice("flip \(item.id, privacy: .public)") }

    @ViewBuilder private func cell(_ item: Item) -> some View {
        switch item.id {
        case "q:hand-heart": face(item).onTapGesture { send(item) }.contextMenu { menu(item) }.accessibilityElement().accessibilityLabel("試1")
        case "q:heart-hands": Button { send(item) } label: { face(item) }.contextMenu { menu(item).buttonStyle(.automatic) }.accessibilityLabel("試2")
        case "q:love-letter": Button { send(item) } label: { face(item) }.contextMenu { Button("お気に入り") { tick(item) }; Button("カテゴリ") {} }.accessibilityLabel("試3")
        case "q:kiss": Button { send(item) } label: { face(item) }.buttonStyle(.borderless).contextMenu { Button("お気に入り") { tick(item) }; Button("カテゴリ") {} }.accessibilityLabel("試4")
        default: Button { send(item) } label: { face(item) }.contextMenu { menu(item) }.accessibilityLabel(title(item))
        }
    }

    private func title(_ item: Item) -> String {
        if case .icon(let name, _) = item { IconCatalog.names[name] ?? name } else { "スタンプ" }
    }

    @ViewBuilder private func menu(_ item: Item) -> some View {
        let isLiked = prefs.values.likedStickers.contains(item.id)
        Button { Logger(subsystem: "talku", category: "sticker").notice("flip \(item.id, privacy: .public)"); withAnimation { Self.flip(item.id, in: &prefs.values.likedStickers) } } label: {
            Label(isLiked ? "お気に入りから外す" : "お気に入り", image: isLiked ? "q-heart-fill" : "q-heart")
        }
        Menu {
            ForEach(prefs.values.boxes) { box in
                Button {
                    guard let place = prefs.values.boxes.firstIndex(where: { $0.id == box.id }) else { return }
                    withAnimation { Self.flip(item.id, in: &prefs.values.boxes[place].items) }
                } label: { Label(box.name, image: box.items.contains(item.id) ? "q-check" : "q-folder") }
            }
            Button { ask(Naming(item: item.id)) } label: { Label("新しいカテゴリ", image: "q-folder-plus") }
        } label: { Label("カテゴリ", image: "q-folder") }
        if case .mine(let sticker) = item {
            Button(role: .destructive) { deleting = sticker } label: { Label("削除", image: "q-trash") }.tint(.red)
        }
    }

    private static func flip(_ id: String, in list: inout [String]) {
        if let place = list.firstIndex(of: id) { list.remove(at: place) } else { list.insert(id, at: 0) }
    }

    private func ask(_ naming: Naming) {
        name = naming.box?.name ?? ""
        self.naming = naming
    }

    private func save(_ naming: Naming) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        guard !name.isEmpty else { return }
        withAnimation {
            if let box = naming.box {
                if let place = prefs.values.boxes.firstIndex(where: { $0.id == box.id }) { prefs.values.boxes[place].name = name }
            } else {
                let box = StickerBox(name: name, items: naming.item.map { [$0] } ?? [])
                prefs.values.boxes.append(box)
                prefs.values.stickerTab = box.id
            }
        }
    }

    private func add() {
        guard let item = photo else { return }
        photo = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            guard let data = try? await item.loadTransferable(type: Data.self), let art = await Files.sticker(data) else {
                store.notice = "画像を読み込めませんでした。"
                return
            }
            store.addSticker(art)
        }
    }

    private func send(_ item: Item) {
        switch item {
        case .icon(let name, let tint): talk.post(.sticker, data: MessageData(icon: name, tint: tint.rawValue))
        case .mine(let sticker):
            Task {
                guard let image = await Files.image(sticker.key, maxPixel: 512) else { return }
                talk.post(.sticker, data: MessageData(key: sticker.key, width: image.size.width, height: image.size.height))
            }
        }
    }
}

/// 調べる用。指の先にある部品と、その指の動きの状態を書き出す
@MainActor final class Spy: NSObject {
    static let shared = Spy()
    private var clock: CADisplayLink?, last = ""

    func start() {
        guard clock == nil else { return }
        let clock = CADisplayLink(target: self, selector: #selector(tick))
        clock.add(to: .main, forMode: .common)
        self.clock = clock
    }

    @objc private func tick() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        var text = ""
        for window in scene.windows where !window.isHidden {
            text += "W \(type(of: window)) \(window.windowLevel.rawValue) tops \(window.subviews.map { String(describing: type(of: $0)) })\n"
            var view = window.hitTest(CGPoint(x: 116, y: 501), with: nil)
            while let now = view {
                let moves = (now.gestureRecognizers ?? []).map { "\(type(of: $0)):\($0.state.rawValue)\($0.isEnabled ? "" : "x")" }
                text += "  \(type(of: now)) \(moves)\n"
                view = now.superview
            }
        }
        guard text != last else { return }
        last = text
        for line in text.split(separator: "\n") { Logger(subsystem: "talku", category: "spy").notice("\(line, privacy: .public)") }
    }
}
