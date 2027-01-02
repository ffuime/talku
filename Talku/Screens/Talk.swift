import SwiftUI

/// 開いているルームの、画面の状態。入力、返信や編集、選択など
@MainActor @Observable
final class Talk {
    enum Mode: Equatable {
        case reply(Line), edit(Line)

        var line: Line {
            switch self {
            case .reply(let line), .edit(let line): line
            }
        }
        var isEditing: Bool { if case .edit = self { true } else { false } }
    }

    enum Sheet: Identifiable {
        case emoji(Line), tree(String), schedule(Line?), pins, laters, media, search, place, backdrop

        var id: String {
            switch self {
            case .emoji(let line): "emoji \(line.id)"
            case .tree(let id): "tree \(id)"
            case .schedule(let line): "schedule \(line?.id ?? "")"
            case .pins: "pins"
            case .laters: "laters"
            case .media: "media"
            case .search: "search"
            case .place: "place"
            case .backdrop: "backdrop"
            }
        }
    }

    let room: Room
    var text = ""
    private(set) var mode: Mode?
    var selection: Set<String>?
    var sheet: Sheet?
    /// 飛ぶ先のメッセージ。着いたら nil に戻る
    var jump: String?
    /// 飛んだ先で、一瞬だけ色を付ける
    var flash: String?
    /// 大きく開いている写真
    var photo: Line?
    let spots = Spots(radius: 18, pixel: 900)
    /// 開いているファイル
    var preview: URL?
    /// 入力欄を持ち上げているもの
    let dock = Dock()
    /// 吹き出しの長押し
    let menu = BubbleMenu()
    private(set) var isStamping = false
    @ObservationIgnored private var draft = ""
    private var store: Store { Store.shared }

    /// 送ったばかりのメッセージ。入力欄から飛び出すあいだだけ入る
    private(set) var launch: Launch?
    /// 画面の中での、入力欄の場所
    @ObservationIgnored var field = CGRect.zero

    private func fly(_ id: String, isText: Bool) {
        guard field.width > 0 else { return }
        let new = Launch(id: id, field: field, isText: isText)
        launch = new
        Task {
            try? await Task.sleep(for: .seconds(1))
            if launch == new { launch = nil }
        }
    }

    /// 返信ツリーの中か。中では、何も選ばなければ tail への返信になる
    let isThread: Bool
    @ObservationIgnored var tail: String?

    init(room: Room, isThread: Bool = false) {
        self.room = room
        self.isThread = isThread
    }

    // MARK: スタンプの画面

    func showStickers() {
        isStamping = true
        dock.openPanel()
    }

    func hideStickers() {
        guard isStamping || dock.showsPanel else { return }
        isStamping = false
        dock.closePanel()
    }

    /// 文字を打ち始めた。スタンプの画面は、キーボードの後ろに隠れてから片付く
    func beginTyping() {
        guard isStamping else { return }
        isStamping = false
        Task {
            // 外付けのキーボードだと、画面のキーボードは出ない
            try? await Task.sleep(for: .milliseconds(700))
            if dock.keyboard < 1, !isStamping { dock.closePanel() }
        }
    }

    // MARK: 「@」

    /// 打ちかけの「@」を、選んだルームの名前にする
    func mention(_ room: Room) {
        guard let typing = Mention.typing(in: text) else { return }
        text.replaceSubrange(typing.range, with: "@\(room.name) ")
    }

    // MARK: 送る

    var cleanText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func set(_ mode: Mode?) { withAnimation(.snappy(duration: 0.25)) { self.mode = mode } }

    func reply(to line: Line) {
        if mode?.isEditing == true { text = draft }
        set(.reply(line))
        // SwiftUIの合図は、指の動きの中から出すと届かないことがあるので、入力欄を直接選ぶ
        dock.type()
    }

    func edit(_ line: Line) {
        if mode?.isEditing != true { draft = text }
        set(.edit(line))
        text = line.text
        dock.type()
    }

    func cancelMode() {
        if mode?.isEditing == true { text = draft }
        set(nil)
    }

    /// 入力した文字を送る。編集中なら書き換える
    func send(_ way: Store.Way = .init()) {
        let text = String(cleanText.prefix(4000))
        guard !text.isEmpty else { return }
        if case .edit(let line) = mode {
            if let message = store.message(line.id) { withAnimation { store.edit(message, text: text) } }
            cancelMode()
            return
        }
        var way = way
        way.reply = way.reply ?? tail
        if case .reply(let line) = mode {
            way.reply = line.id
            set(nil)
        }
        withAnimation { fly(store.say(text, in: room, way: way), isText: true) }
        self.text = ""
    }

    func post(_ kind: MessageKind = .text, text: String = "", data: MessageData? = nil, file: Data? = nil, way: Store.Way = .init()) {
        var way = way
        way.reply = way.reply ?? tail
        if case .reply(let line) = mode {
            way.reply = line.id
            set(nil)
        }
        withAnimation { fly(store.send(kind, text: text, data: data, file: file, to: room, way: way), isText: false) }
    }

    /// group は、一度に選んだ写真のまとまり
    func post(photo raw: Data, group: String? = nil) async {
        guard let photo = await Files.photo(raw, Prefs.now.quality) else {
            store.notice = "写真を読み込めませんでした。"
            return
        }
        post(.image, data: MessageData(key: UUID().uuidString, width: photo.size.width, height: photo.size.height, group: group), file: photo.data)
    }

    func post(fileAt url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= Files.limit else {
            store.notice = "30MBより大きいファイルは送れません。"
            return
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            store.notice = "ファイルを読み込めませんでした。"
            return
        }
        post(.file, data: MessageData(key: UUID().uuidString, name: String(url.lastPathComponent.suffix(200)), size: data.count), file: data)
    }

    // MARK: メッセージへの操作

    func toggle(_ lines: [Line]) {
        let ids = Set(lines.map(\.id))
        if selection?.isDisjoint(with: ids) == false { selection?.subtract(ids) } else { selection?.formUnion(ids) }
    }

    func react(_ line: Line, _ emoji: String) { change(line) { store.react($0, emoji) } }
    func setPinned(_ line: Line, _ value: Bool) { change(line) { store.setPinned($0, value) } }
    func setLater(_ line: Line, _ value: Bool) { change(line) { store.setLater($0, value) } }
    /// 隠されたメッセージを開く。一度開いたら、開いたまま
    func unseal(_ line: Line) {
        Haptic.tap(.light)
        change(line) { store.unseal($0) }
    }

    func unsend(_ line: Line) {
        if mode?.line.id == line.id { cancelMode() }
        change(line) { store.unsend($0) }
    }

    func hide(_ ids: Set<String>) {
        if let mode, ids.contains(mode.line.id) { cancelMode() }
        withAnimation { store.hide(ids.compactMap(store.message)) }
    }

    private func change(_ line: Line, _ action: (Message) -> Void) {
        guard let message = store.message(line.id) else { return }
        withAnimation(.snappy) { action(message) }
    }

    /// 写真は自前の画面で、ファイルはiOSの画面で開く
    func open(_ line: Line) {
        if line.kind == .image { withoutAnimation { photo = line } } else { Task { preview = await Self.copy(line) } }
    }

    static func copy(_ line: Line) async -> URL? {
        guard let key = line.data.key, let url = await Files.load(key) else {
            Store.shared.notice = "ファイルを取り出せませんでした。"
            return nil
        }
        let name = (line.data.name ?? "写真.jpg").replacingOccurrences(of: "/", with: "-")
        let folder = URL.temporaryDirectory.appending(path: "preview-\(key)", directoryHint: .isDirectory)
        let copy = folder.appending(path: name)
        if !FileManager.default.fileExists(atPath: copy.path(percentEncoded: false)) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: url, to: copy)
        }
        return copy
    }
}
