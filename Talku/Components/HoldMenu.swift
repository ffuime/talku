import SwiftUI

/// 長押しのメニューの1行
struct MenuRow: Identifiable {
    let title: String
    let icon: String
    var isRed = false
    /// 押すと、この中身に入れ替わる
    var children: [MenuRow] = []
    var run: () -> Void = {}

    var id: String { title }
}

/// 長押ししたメッセージ。画面のいちばん上に、吹き出しとメニューを重ねて出す
@MainActor @Observable
final class HoldStage {
    static let shared = HoldStage()

    struct Item {
        let line: Line
        let row: TalkRow
        let talk: Talk
        /// 押したときの、吹き出しの場所
        let frame: CGRect
        /// 押したときに、吹き出しが持ち上がっていた高さ
        let lift: CGFloat
    }

    private(set) var item: Item?
    /// 指を離さずに滑らせて選んでいるもの
    private(set) var hot: String?
    @ObservationIgnored fileprivate var targets: [String: (frame: CGRect, run: () -> Void)] = [:]
    @ObservationIgnored private var start: CGPoint?
    @ObservationIgnored private var isSliding = false

    func open(_ line: Line, _ row: TalkRow, _ talk: Talk, _ frame: CGRect, at point: CGPoint) {
        guard item == nil else { return }
        Haptic.tap()
        targets = [:]
        hot = nil
        start = point
        isSliding = false
        item = Item(line: line, row: row, talk: talk, frame: frame, lift: talk.dock.lift)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if talk.isStamping { talk.hideStickers() }
    }

    fileprivate func clear() { item = nil }

    func slide(to point: CGPoint) {
        guard item != nil, let start else { return }
        if !isSliding, hypot(point.x - start.x, point.y - start.y) < 14 { return }
        isSliding = true
        let found = targets.first { $0.value.frame.contains(point) }?.key
        guard found != hot else { return }
        hot = found
        if found != nil { Haptic.tick() }
    }

    func release() {
        if let hot { targets[hot]?.run() }
        hot = nil
        start = nil
    }
}

/// 部品が画面のどこにあるかを、いつでも測れるようにする目印
private struct AnchorView: UIViewRepresentable {
    @MainActor final class Box {
        weak var view: UIView?
        var frame: CGRect? { view.flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: nil) } }
    }

    let box: Box

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        box.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { box.view = view }
}

/// 長押しでメニューを出す。2回続けて押したときの動きも、ここで受け取る
struct Held: ViewModifier {
    let line: Line
    let row: TalkRow
    let talk: Talk
    @State private var box = AnchorView.Box()

    func body(content: Content) -> some View {
        content
            .modifier(Away(id: line.id))
            .background(AnchorView(box: box))
            .gesture(TapGesture(count: 2).onEnded { twice() }, isEnabled: Prefs.now.doubleTap != .none && line.isSent)
            .gesture(HoldGesture(isOn: talk.selection == nil) { point in
                if let frame = box.frame { HoldStage.shared.open(line, row, talk, frame, at: point) }
            })
            .accessibilityAction(named: "メニュー") { if let frame = box.frame { HoldStage.shared.open(line, row, talk, frame, at: .zero) } }
    }

    private func twice() {
        Haptic.tap(.light)
        switch Prefs.now.doubleTap {
        case .none: break
        case .react: if let emoji = Prefs.now.quick.first { talk.react(line, emoji) }
        case .reply: talk.reply(to: line)
        }
    }

    /// 上に重ねて出しているあいだ、元の場所では隠しておく
    private struct Away: ViewModifier {
        let id: String

        func body(content: Content) -> some View {
            let isAway = HoldStage.shared.item?.line.id == id
            content.disabled(isAway).opacity(isAway ? 0 : 1)
        }
    }
}

private struct HoldGesture: UIGestureRecognizerRepresentable {
    let isOn: Bool
    let began: (CGPoint) -> Void

    init(isOn: Bool, began: @escaping (CGPoint) -> Void) {
        self.isOn = isOn
        self.began = began
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// 写真などのボタンの上でも受け取る。スクロールとは同時に動かさない
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { !(other is UIPanGestureRecognizer) }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.34
        press.delegate = context.coordinator
        press.isEnabled = isOn
        return press
    }

    func updateUIGestureRecognizer(_ press: UILongPressGestureRecognizer, context: Context) { if press.isEnabled != isOn { press.isEnabled = isOn } }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        let point = press.location(in: nil)
        switch press.state {
        case .began: began(point)
        case .changed: HoldStage.shared.slide(to: point)
        case .ended, .cancelled: HoldStage.shared.release()
        default: break
        }
    }
}

// MARK: 重ねて出す画面

struct HoldOverlay: View {
    private static let rowHeight: CGFloat = 46, menuWidth: CGFloat = 252, paletteHeight: CGFloat = 56, gap: CGFloat = 10

    let item: HoldStage.Item

    private let stage = HoldStage.shared
    private let store = Store.shared
    @Environment(\.colorScheme) private var scheme
    @State private var isOpen = false
    @State private var isClosing = false
    @State private var branch: MenuRow?

    private var line: Line { item.line }
    private var talk: Talk { item.talk }
    private var isMine: Bool { item.row.isMine }

    var body: some View {
        GeometryReader { geo in
            let edge = geo.safeAreaInsets, width = geo.size.width + edge.leading + edge.trailing
            let place = place(top: edge.top + 6, bottom: edge.top + geo.size.height - 4)
            let home = item.frame.offsetBy(dx: 0, dy: isClosing ? item.lift - talk.dock.lift : 0)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(isOpen ? scheme == .dark ? 0.66 : 0.5 : 0)
                    .onTapGesture { close() }
                    .accessibilityLabel("メニューを閉じる")
                    .accessibilityAddTraits(.isButton)
                bubble
                    .frame(width: item.frame.width, height: item.frame.height)
                    .scaleEffect(isOpen ? place.scale : 1, anchor: isMine ? .topTrailing : .topLeading)
                    .offset(x: item.frame.minX, y: isOpen ? place.y : home.minY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if line.isSent {
                    palette
                        .scaleEffect(isOpen ? 1 : 0.35, anchor: isMine ? .bottomTrailing : .bottomLeading)
                        .opacity(isOpen ? 1 : 0)
                        .offset(x: side(paletteWidth, width), y: (isOpen ? place.y : home.minY) - Self.paletteHeight - Self.gap)
                }
                menu
                    .scaleEffect(isOpen ? 1 : 0.35, anchor: isMine ? .topTrailing : .topLeading)
                    .opacity(isOpen ? 1 : 0)
                    .offset(x: side(Self.menuWidth, width), y: (isOpen ? place.y + item.frame.height * place.scale : home.maxY) + Self.gap)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
        .onAppear { withAnimation(.spring(duration: 0.36, bounce: 0.24)) { isOpen = true } }
        .accessibilityAddTraits(.isModal)
    }

    /// 上の絵文字と下のメニューが画面に収まる場所。長い吹き出しは縮める
    private func place(top: CGFloat, bottom: CGFloat) -> (y: CGFloat, scale: CGFloat) {
        let above = top + (line.isSent ? Self.paletteHeight + Self.gap : 0), below = bottom - Self.gap - height(sections), tall = item.frame.height
        let scale = max(0.2, min(1, (below - above) / max(1, tall)))
        return (max(above, min(item.frame.minY, below - tall * scale)), scale)
    }

    /// 吹き出しの側にそろえる
    private func side(_ width: CGFloat, _ screen: CGFloat) -> CGFloat {
        min(max(10, isMine ? item.frame.maxX - width : item.frame.minX), screen - width - 10)
    }

    private func close(then next: (() -> Void)? = nil) {
        guard !isClosing else { return }
        isClosing = true
        withAnimation(.spring(duration: 0.26, bounce: 0.08)) { isOpen = false } completion: {
            withoutAnimation { stage.clear() }
            next?()
        }
    }

    @ViewBuilder private var bubble: some View {
        if line.kind == .image {
            FileImage(key: line.data.key ?? "", maxPixel: talk.spots.pixel)
                .scaledToFill()
                .frame(width: item.frame.width, height: item.frame.height)
                .background(Color.partnerBubble)
                .clipShape(.rect(cornerRadius: talk.spots.radius))
        } else {
            BubbleView(row: item.row, talk: talk)
        }
    }

    // MARK: 絵文字

    private var paletteWidth: CGFloat { CGFloat(Prefs.now.quick.count + 1) * 45 + 16 }

    private var palette: some View {
        let mine = line.reactions[store.myID]
        return HStack(spacing: 0) {
            ForEach(Array(Prefs.now.quick.enumerated()), id: \.offset) { index, emoji in
                target("emoji \(index)", emoji) { close { talk.react(line, emoji) } } label: { isHot in
                    Text(emoji)
                        .font(.system(size: 29))
                        .scaleEffect(isHot ? 1.3 : 1)
                        .frame(width: 45, height: Self.paletteHeight)
                        .background { if mine == emoji { Circle().fill(Color.primary.opacity(0.16)).frame(width: 43, height: 43) } }
                }
                .scaleEffect(isOpen ? 1 : 0.4)
                .animation(isOpen ? .spring(duration: 0.4, bounce: 0.45).delay(0.03 + Double(index) * 0.022) : .default, value: isOpen)
            }
            target("emoji more", "ほかの絵文字") { close { talk.sheet = .emoji(line) } } label: { isHot in
                DashedSmile().scaleEffect(isHot ? 1.2 : 1).frame(width: 45, height: Self.paletteHeight)
            }
        }
        .padding(.horizontal, 8)
        .glassEffect(.regular, in: .capsule)
    }

    /// 指を滑らせて離しても、押しても選べるもの
    private func target<Label: View>(_ id: String, _ title: String, run: @escaping () -> Void, @ViewBuilder label: (Bool) -> Label) -> some View {
        let isHot = stage.hot == id
        return Button(action: run) { label(isHot).contentShape(.rect) }
            .buttonStyle(.plain)
            .animation(.snappy(duration: 0.15), value: isHot)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.targets[id] = ($0, run) }
            .onDisappear { stage.targets[id] = nil }
            .accessibilityLabel(title)
    }

    // MARK: メニュー

    private func height(_ sections: [[MenuRow]]) -> CGFloat {
        CGFloat(sections.reduce(0) { $0 + $1.count }) * Self.rowHeight + CGFloat(max(0, sections.count - 1)) * 13 + 14
    }

    private var menu: some View {
        VStack(spacing: 0) {
            if let branch {
                row(MenuRow(title: branch.title, icon: "chevron-left") { withAnimation(.snappy(duration: 0.25)) { self.branch = nil } }, stays: true)
                divider
                ForEach(branch.children) { row($0) }
            } else {
                let sections = sections
                ForEach(sections.indices, id: \.self) { index in
                    if index > 0 { divider }
                    ForEach(sections[index]) { row($0) }
                }
            }
        }
        .padding(.vertical, 7)
        .frame(width: Self.menuWidth)
        .clipShape(.rect(cornerRadius: 28))
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }

    private var divider: some View { Divider().padding(.horizontal, 20).padding(.vertical, 6).frame(height: 13) }

    private func row(_ row: MenuRow, stays: Bool = false) -> some View {
        target(row.title, row.title) {
            if stays { row.run() } else if row.children.isEmpty { close(then: row.run) } else { withAnimation(.snappy(duration: 0.25)) { branch = row } }
        } label: { isHot in
            HStack(spacing: 15) {
                QIcon(name: row.icon, size: 23)
                Text(row.title).font(.ui(.body)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if !row.children.isEmpty { QIcon(name: "chevron-right", size: 18).foregroundStyle(.secondary) }
            }
            .foregroundStyle(row.isRed ? Color.red : Color.primary)
            .padding(.horizontal, 20)
            .frame(height: Self.rowHeight)
            .background { if isHot { RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.12)).padding(.horizontal, 8) } }
        }
    }

    // MARK: 中身

    private var sections: [[MenuRow]] { line.isScheduled ? scheduled : line.isSent ? sent : [copy + [unsend]] }

    private var sent: [[MenuRow]] {
        let hasTree = item.row.trees.contains(line.id)
        var main: [MenuRow] = []
        // 返信するだけなら、階層にしない
        if isMine, !hasTree {
            main.append(reply("返信"))
        } else {
            var children = [reply("返信する")]
            if !isMine {
                let isMarked = line.laterBy != nil
                children.append(MenuRow(title: isMarked ? "マークを外す" : "あとで返信としてマーク", icon: "bookmark") { talk.setLater(line, !isMarked) })
            }
            if hasTree { children.append(MenuRow(title: "返信ツリー", icon: "thread") { talk.sheet = .tree(line.id) }) }
            main.append(MenuRow(title: "返信", icon: "reply", children: children))
        }
        if isMine, line.kind == .text { main.append(edit) }
        main.append(MenuRow(title: line.isPinned ? "ピン留めを外す" : "ピン留め", icon: line.isPinned ? "pin-off" : "pin") { talk.setPinned(line, !line.isPinned) })
        main += copy
        main.append(MenuRow(title: "選択", icon: "cursor") { withAnimation { talk.selection = Set(item.row.lines.map(\.id)) } })
        var red = [MenuRow(title: "自分の画面から削除", icon: "trash", isRed: true) { talk.hide([line.id]) }]
        if item.row.unsendable.contains(line.id) { red.append(unsend) }
        return [main, red]
    }

    private var scheduled: [[MenuRow]] {
        var main = [MenuRow(title: "今すぐ送信", icon: "send") { if let message = store.message(line.id) { store.reschedule(message, to: nil) } },
                    MenuRow(title: "時刻を変更", icon: "calendar-clock") { talk.sheet = .schedule(line) }]
        if line.kind == .text { main.append(edit) }
        return [main + copy, [MenuRow(title: "送信予約を削除", icon: "trash", isRed: true) { talk.unsend(line) }]]
    }

    private func reply(_ title: String) -> MenuRow { MenuRow(title: title, icon: "reply") { talk.reply(to: line) } }
    private var edit: MenuRow { MenuRow(title: "編集", icon: "pencil") { talk.edit(line) } }
    private var unsend: MenuRow { MenuRow(title: "送信取消", icon: "undo", isRed: true) { talk.unsend(line) } }

    private var copy: [MenuRow] {
        switch line.kind {
        case .text: [MenuRow(title: "コピー", icon: "copy") { UIPasteboard.general.string = line.text }]
        case .image: [MenuRow(title: "コピー", icon: "copy") {
            Task { if let key = line.data.key, let image = await Files.image(key, maxPixel: 2048) { UIPasteboard.general.image = image } }
        }]
        default: []
        }
    }
}

/// 点線の丸の顔。ほかの絵文字を選ぶ
private struct DashedSmile: View {
    var body: some View {
        ZStack {
            Circle().stroke(style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [4.6, 4.43])).frame(width: 23, height: 23)
            Circle().frame(width: 2.8, height: 2.8).offset(x: -3.7, y: -2.2)
            Circle().frame(width: 2.8, height: 2.8).offset(x: 3.7, y: -2.2)
            Path { path in path.addArc(center: CGPoint(x: 11.5, y: 11.8), radius: 5.2, startAngle: .degrees(25), endAngle: .degrees(155), clockwise: false) }
                .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: 23, height: 23)
        }
        .foregroundStyle(Color.primary)
    }
}
