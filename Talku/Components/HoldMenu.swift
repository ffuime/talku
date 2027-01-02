import SwiftUI

/// 長押しのメニューの1行
struct MenuRow: Identifiable {
    let title: String
    let icon: String
    var isRed = false
    /// 押すと開く、次の階層
    var children: [MenuRow] = []
    var run: () -> Void = {}

    var id: String { title }
}

/// 吹き出しに、長押しと2回続けて押したときの動きを付ける
struct Held: ViewModifier {
    let line: Line
    let row: TalkRow
    let talk: Talk

    func body(content: Content) -> some View {
        content
            .opacity(talk.menu.lifted == line.id ? 0 : 1)
            .background(HeldMark(line: line, row: row, talk: talk))
            .gesture(TapGesture(count: 2).onEnded { twice() }, isEnabled: Prefs.now.doubleTap != .none && line.isSent)
            .accessibilityActions {
                ForEach(MenuItems(line: line, row: row, talk: talk).flat) { item in Button(item.title, action: item.run) }
            }
    }

    private func twice() {
        Haptic.tap(.light)
        switch Prefs.now.doubleTap {
        case .none: break
        case .react: if let emoji = Prefs.now.quick.first { talk.react(line, emoji) }
        case .reply: talk.reply(to: line)
        }
    }
}

/// 吹き出しの後ろに敷く、見えない目印。どこを長押ししたかを、ここから探す
private struct HeldMark: UIViewRepresentable {
    let line: Line
    let row: TalkRow
    let talk: Talk

    final class Mark: UIView {
        var held: HeldMark?
    }

    func makeUIView(context: Context) -> Mark {
        let mark = Mark()
        mark.isUserInteractionEnabled = false
        mark.held = self
        talk.menu.marks.add(mark)
        return mark
    }

    func updateUIView(_ mark: Mark, context: Context) { mark.held = self }
}

// MARK: iOSのメニュー

/// 吹き出しの長押し。メニューも、浮き上がる動きも、iOSのものをそのまま使う。
/// リアクションの列だけは、iOSに付ける方法がない(iOS 27からは、Appleのアプリにしか許されていない)ので、浮いた吹き出しに重ねて出す
@MainActor @Observable
final class BubbleMenu: NSObject, UIContextMenuInteractionDelegate {
    /// 浮き上がっているメッセージ。元の場所では隠しておく
    private(set) var lifted: String?
    @ObservationIgnored fileprivate let marks = NSHashTable<HeldMark.Mark>.weakObjects()
    @ObservationIgnored private var press: UIContextMenuInteraction?
    @ObservationIgnored private weak var scroll: UIScrollView?
    @ObservationIgnored private var item: Item?

    /// 1回分の長押し
    @MainActor private final class Item {
        let held: HeldMark
        /// 浮き上がらせる絵。リアクションを出す高さを、上に空けておく
        let picture = UIView()
        let space: CGFloat
        let shape: Path
        /// 吹き出しの場所(スクロールの中で)
        var frame: CGRect
        var bar: ReactionBar?
        var isShown = false
        /// メニューが閉じきってから行うこと
        var next: (() -> Void)?

        init(held: HeldMark, frame: CGRect, image: UIImage?) {
            self.held = held
            self.frame = frame
            space = held.line.isSent ? ReactionBar.height + ReactionBar.gap : 0
            let bounds = CGRect(x: 0, y: space, width: frame.width, height: frame.height)
            switch held.line.kind {
            case .image: shape = Path(roundedRect: bounds, cornerRadius: held.talk.spots.radius, style: .continuous)
            case .sticker: shape = Path(bounds)
            case .location: shape = Path(roundedRect: bounds, cornerRadius: 18, style: .continuous)
            default: shape = BubbleView.shape(held.row).path(in: bounds)
            }
            picture.frame = CGRect(x: 0, y: 0, width: frame.width, height: frame.height + space)
            let face = UIImageView(image: image)
            face.frame = bounds
            picture.addSubview(face)
        }
    }

    func attach(to scroll: UIScrollView) {
        guard self.scroll !== scroll else { return }
        if let press { press.view?.removeInteraction(press) }
        let press = UIContextMenuInteraction(delegate: self)
        scroll.addInteraction(press)
        self.press = press
        self.scroll = scroll
    }

    /// その場所にある吹き出し。横に送る写真の、はみ出して見えない所は数えない
    private func mark(at point: CGPoint) -> HeldMark.Mark? {
        guard let scroll else { return nil }
        return marks.allObjects.first { mark in
            guard mark.window != nil, mark.convert(mark.bounds, to: scroll).contains(point) else { return false }
            var parent = mark.superview
            while let view = parent, view !== scroll {
                if view.clipsToBounds, !view.convert(view.bounds, to: scroll).contains(point) { return false }
                parent = view.superview
            }
            return parent === scroll
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        let began = CACurrentMediaTime()
        let hit = mark(at: location)
        NSLog("HOLD ask at \(location) hit \(hit != nil) marks \(marks.allObjects.count) live \(marks.allObjects.filter { $0.window != nil }.count) held \(hit?.held != nil) selecting \(hit?.held?.talk.selection != nil)")
        guard let scroll, let mark = hit, let held = mark.held, held.talk.selection == nil else { return nil }
        let frame = mark.convert(mark.bounds, to: scroll)
        let item = Item(held: held, frame: frame, image: Self.draw(held, frame.size, scroll.traitCollection))
        NSLog("HOLD drew \(CACurrentMediaTime() - began)")
        self.item = item
        return UIContextMenuConfiguration(identifier: held.line.id as NSString, previewProvider: nil) { _ in
            MenuItems(line: held.line, row: held.row, talk: held.talk).menu { run in
                // 閉じる動きと、画面が変わる動きが重ならないようにする
                if item.isShown { item.next = run } else { run() }
            }
        }
    }

    /// SwiftUIを絵にする仕組みは、最初の1回だけ用意に時間がかかる。長押しの途中で待たせないように、先に済ませる
    static func warmUp() { _ = ImageRenderer(content: Text("あ")).uiImage }

    /// 吹き出しを絵にする
    private static func draw(_ held: HeldMark, _ size: CGSize, _ traits: UITraitCollection) -> UIImage? {
        let line = held.line
        let renderer = ImageRenderer(content: Group {
            if line.kind == .image {
                FileImage(key: line.data.key ?? "", maxPixel: held.talk.spots.pixel).scaledToFill().frame(width: size.width, height: size.height).background(Color.partnerBubble).clipped()
            } else {
                BubbleView(row: held.row, talk: held.talk)
            }
        }
        .frame(width: size.width, height: size.height)
        .tint(Color.primary)
        .environment(\.colorScheme, traits.userInterfaceStyle == .dark ? .dark : .light)
        .environment(\.locale, Locale(identifier: "ja_JP"))
        .environment(\.font, Look.shared.font == .system ? nil : .ui(.body)))
        renderer.scale = traits.displayScale
        renderer.proposedSize = ProposedViewSize(size)
        return renderer.uiImage
    }

    private func preview(_ item: Item) -> UITargetedPreview? {
        guard let scroll, scroll.window != nil else { return nil }
        let id = item.held.line.id
        // 閉じるときは、いまの場所へ戻す。消えていたら、最後にあった場所へ
        if let mark = marks.allObjects.first(where: { $0.held?.line.id == id && $0.window != nil && $0.isDescendant(of: scroll) }) {
            item.frame.origin = mark.convert(mark.bounds, to: scroll).origin
        }
        let look = UIPreviewParameters(), path = UIBezierPath(cgPath: item.shape.cgPath)
        look.backgroundColor = .clear
        look.shadowPath = item.held.line.kind == .sticker ? UIBezierPath() : path
        // 上に空けた分も、メニューの置き場所を決めるときに数えてもらう
        let whole = UIBezierPath(cgPath: item.shape.cgPath)
        if item.space > 0 { whole.append(UIBezierPath(rect: CGRect(x: 0, y: 0, width: item.frame.width, height: 0.2))) }
        look.visiblePath = whole
        let center = CGPoint(x: item.frame.midX, y: item.frame.midY - item.space / 2)
        return UITargetedPreview(view: item.picture, parameters: look, target: UIPreviewTarget(container: scroll, center: center))
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? { item.flatMap(preview) }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? { item.flatMap(preview) }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        guard let item, let scroll else { return }
        let held = item.held
        item.isShown = true
        NSLog("HOLD shown")
        withoutAnimation { lifted = held.line.id }
        scroll.window?.endEditing(true)
        held.talk.hideStickers()
        guard held.line.isSent else { return }
        let bar = ReactionBar(line: held.line, isMine: held.row.isMine, over: item.picture, space: item.space, screen: scroll.bounds.width, traits: scroll.traitCollection) { [weak interaction] run in
            item.next = run
            interaction?.dismissMenu()
        } react: { held.talk.react(held.line, $0) } more: { held.talk.sheet = .emoji(held.line) }
        item.bar = bar
        bar.show(from: scroll, at: item.frame)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        guard let item, item.held.line.id as NSString == configuration.identifier as? NSString else { return }
        let end = { [self] in
            item.isShown = false
            item.bar?.remove()
            if self.item === item {
                withoutAnimation { lifted = nil }
                self.item = nil
            }
            item.next?()
            item.next = nil
        }
        guard let animator else { return end() }
        animator.addAnimations { item.bar?.fade() }
        animator.addCompletion(end)
    }
}

// MARK: リアクション

/// 浮いた吹き出しの上に出る、絵文字の列。吹き出しが動くあいだ、ついて動く
@MainActor private final class ReactionBar: NSObject {
    static let height: CGFloat = 56, gap: CGFloat = 10
    private static let cell: CGFloat = 45

    private let host: UIHostingController<Palette>
    private let isMine: Bool
    private let space: CGFloat
    private weak var picture: UIView?
    private var clock: CADisplayLink?
    private var ticks = 0
    private weak var scroll: UIScrollView?
    private var home: CGRect = .zero

    init(line: Line, isMine: Bool, over picture: UIView, space: CGFloat, screen: CGFloat, traits: UITraitCollection, close: @escaping (@escaping () -> Void) -> Void,
         react: @escaping (String) -> Void, more: @escaping () -> Void) {
        self.isMine = isMine
        self.picture = picture
        self.space = space
        let width = screen - 20
        let count = CGFloat(Prefs.now.quick.count + 1), cell = min(Self.cell, (width - 16) / count)
        host = UIHostingController(rootView: Palette(chosen: line.reactions[Store.shared.myID], cell: cell, height: Self.height) { emoji in close { react(emoji) } } more: { close(more) })
        super.init()
        host.safeAreaRegions = []
        host.overrideUserInterfaceStyle = traits.userInterfaceStyle
        host.view.backgroundColor = .clear
        host.view.bounds = CGRect(x: 0, y: 0, width: cell * count + 16, height: Self.height)
        host.view.layer.anchorPoint = CGPoint(x: isMine ? 1 : 0, y: 1)
    }

    /// frame は、スクロールの中での吹き出しの場所
    func show(from scroll: UIScrollView, at frame: CGRect) {
        self.scroll = scroll
        home = frame
        host.view.alpha = 0
        host.view.transform = CGAffineTransform(scaleX: 0.35, y: 0.35)
        let clock = CADisplayLink(target: self, selector: #selector(tick))
        clock.add(to: .main, forMode: .common)
        self.clock = clock
    }

    @objc private func tick() {
        ticks += 1
        guard let picture, let view = host.view else { return remove() }
        // 浮いた絵が画面に載るまで待つ。載らなければ、元の場所に合わせる
        let isLifted = picture.window != nil
        guard let window = picture.window ?? scroll?.window, isLifted || ticks > 6 else { return }
        let isNew = view.window == nil
        if ticks == 30 || ticks == 90 {
            var up: UIView? = picture
            while let v = up { note("TREE up \(type(of: v)) \(v.convert(v.bounds, to: nil)) alpha \(v.alpha) hidden \(v.isHidden) t \(v.transform)"); up = v.superview }
            func walk(_ v: UIView, _ depth: Int) {
                guard depth < 14 else { return }
                let name = String(describing: type(of: v))
                note("TREE \(depth) \(name) \(v.convert(v.bounds, to: nil)) \(v === picture ? "PICTURE" : "") sub \(v.subviews.count) layer \(type(of: v.layer))")
                if name.contains("Hosting") || name.contains("Scroll") { return }
                v.subviews.forEach { walk($0, depth + 1) }
            }
            func dig(_ l: CALayer, _ path: String) {
                let name = String(describing: type(of: l))
                if name.contains("Portal") {
                    let source = l.responds(to: NSSelectorFromString("sourceLayer")) ? l.value(forKey: "sourceLayer") as? CALayer : nil
                    var holds = false, p: CALayer? = picture.layer
                    while let q = p { if q === source { holds = true }; p = q.superlayer }
                    note("TREE portal \(path)/\(name) \(l.convert(l.bounds, to: nil)) source \(source.map { "\(type(of: $0)) \($0.bounds) \(String(describing: $0.delegate.map { type(of: $0) }))" } ?? "-") holds \(holds) hidden \(l.isHidden) opacity \(l.opacity)")
                }
                l.sublayers?.forEach { dig($0, path + "/" + String(describing: $0.delegate.map { "\(type(of: $0))" } ?? name)) }
            }
            for w in (window.windowScene?.windows ?? []) { dig(w.layer, "") }
            for w in (window.windowScene?.windows ?? []) { note("TREE window \(type(of: w)) level \(w.windowLevel.rawValue) own \(w === window)"); w.subviews.forEach { walk($0, 1) } }
        }
        if view.superview !== window || window.subviews.last !== view { window.addSubview(view) }

        var bubble: CGRect
        if isLifted {
            let layer = picture.layer.presentation() ?? picture.layer, base = window.layer.presentation() ?? window.layer
            bubble = layer.convert(picture.bounds, to: base)
            let top = space * bubble.height / max(1, picture.bounds.height)
            bubble.origin.y += top
            bubble.size.height -= top
        } else {
            bubble = scroll?.convert(home, to: window) ?? .zero
        }
        let size = view.bounds.size, edge: CGFloat = 10
        let left = min(max(edge, isMine ? bubble.maxX - size.width : bubble.minX), window.bounds.width - size.width - edge)
        let bottom = max(window.safeAreaInsets.top + size.height, bubble.minY - Self.gap)
        view.center = CGPoint(x: isMine ? left + size.width : left, y: bottom)
        if isNew {
            UIView.animate(springDuration: 0.38, bounce: 0.26) {
                view.alpha = 1
                view.transform = .identity
            }
        }
    }

    func fade() {
        host.view.isUserInteractionEnabled = false
        host.view.alpha = 0
        host.view.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
    }

    func remove() {
        clock?.invalidate()
        clock = nil
        host.view.removeFromSuperview()
    }
}

private struct Palette: View {
    /// 自分が付けているもの
    let chosen: String?
    let cell: CGFloat
    let height: CGFloat
    let react: (String) -> Void
    let more: () -> Void
    @State private var isOpen = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(Prefs.now.quick.enumerated()), id: \.offset) { index, emoji in
                Button { react(emoji) } label: {
                    Text(emoji)
                        .font(.system(size: 29))
                        .frame(width: cell, height: height)
                        .background { if chosen == emoji { Circle().fill(Color.primary.opacity(0.16)).frame(width: cell - 2, height: cell - 2) } }
                        .contentShape(.rect)
                }
                .scaleEffect(isOpen ? 1 : 0.4)
                .animation(.spring(duration: 0.4, bounce: 0.45).delay(0.03 + Double(index) * 0.022), value: isOpen)
                .accessibilityLabel(emoji)
            }
            Button(action: more) { DashedSmile().frame(width: cell, height: height).contentShape(.rect) }.accessibilityLabel("ほかの絵文字")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .glassEffect(.regular, in: .capsule)
        .onAppear { isOpen = true }
    }
}

// MARK: 中身

@MainActor private struct MenuItems {
    let line: Line
    let row: TalkRow
    let talk: Talk
    private let store = Store.shared

    init(line: Line, row: TalkRow, talk: Talk) {
        self.line = line
        self.row = row
        self.talk = talk
    }

    private var isMine: Bool { row.isMine }
    private var sections: [[MenuRow]] { line.isScheduled ? scheduled : line.isSent ? sent : [copy + [unsend]] }
    /// 階層をなくして並べたもの。VoiceOverで使う
    var flat: [MenuRow] { sections.flatMap { $0 }.flatMap { $0.children.isEmpty ? [$0] : $0.children } }

    func menu(_ pick: @escaping (@escaping () -> Void) -> Void) -> UIMenu {
        func element(_ row: MenuRow) -> UIMenuElement {
            let image = UIImage(named: "q-\(row.icon)")
            if !row.children.isEmpty { return UIMenu(title: row.title, image: image, children: row.children.map(element)) }
            return UIAction(title: row.title, image: image, attributes: row.isRed ? .destructive : []) { _ in pick(row.run) }
        }
        return UIMenu(children: sections.map { UIMenu(options: .displayInline, children: $0.map(element)) })
    }

    private var sent: [[MenuRow]] {
        let hasTree = row.trees.contains(line.id)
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
        main.append(MenuRow(title: "選択", icon: "cursor") { withAnimation { talk.selection = Set(row.lines.map(\.id)) } })
        var red = [MenuRow(title: "自分の画面から削除", icon: "trash", isRed: true) { talk.hide([line.id]) }]
        if row.unsendable.contains(line.id) { red.append(unsend) }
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

func note(_ text: String) {
    guard let data = (text + "\n").data(using: .utf8) else { return }
    let url = URL(fileURLWithPath: "/tmp/talku-tree.txt")
    if let file = try? FileHandle(forWritingTo: url) { file.seekToEndOfFile(); file.write(data); try? file.close() } else { try? data.write(to: url) }
}
