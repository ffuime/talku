import SwiftUI

/// トークの吹き出し。しっぽは、続けて送ったうちのいちばん下にだけ付き、角から下へ細く出る
struct BubbleShape: Shape {
    /// しっぽが下へ出る長さ。しっぽのある吹き出しは、その分だけ下に余白を取る
    static let tail: CGFloat = 6

    let isMine: Bool
    private var corner: CGFloat
    /// 0から1。しっぽの出ぐあいと、上下の吹き出しへのつながりぐあい
    private var tailed: CGFloat
    private var top: CGFloat
    private var bottom: CGFloat

    init(isMine: Bool, hasTail: Bool, corner: CGFloat = 19, joinsTop: Bool = false, joinsBottom: Bool = false) {
        self.isMine = isMine
        self.corner = corner
        tailed = hasTail ? 1 : 0
        top = joinsTop ? 1 : 0
        bottom = joinsBottom ? 1 : 0
    }

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(corner, tailed), .init(top, bottom)) }
        set {
            corner = newValue.first.first
            tailed = newValue.first.second
            top = newValue.second.first
            bottom = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let tailed = max(0, self.tailed)
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(0, rect.height - Self.tail * tailed))
        let round = max(0, min(corner, body.height / 2)), joined = min(7, round)
        let top = max(0, round + (joined - round) * self.top), bottom = max(0, round + (joined - round) * self.bottom)
        let corners = RectangleCornerRadii(topLeading: isMine ? round : top, bottomLeading: isMine ? round : bottom,
                                           bottomTrailing: isMine ? bottom : round, topTrailing: isMine ? top : round)
        let shape = Path(roundedRect: body, cornerRadii: corners, style: .continuous)
        guard tailed > 0.01 else { return shape }
        /// 引っ込むときは、角から内側へ寄りながら短くなる
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let x = x + (1 - tailed) * 11, y = y > 0 ? y * tailed : y
            return CGPoint(x: isMine ? body.maxX - x : body.minX + x, y: body.maxY + y)
        }
        var tail = Path()
        tail.move(to: point(9, -9))
        tail.addLine(to: point(6.6, -5.2))
        tail.addQuadCurve(to: point(8.1, 4.5), control: point(12.4, -1.2))
        tail.addQuadCurve(to: point(9.2, 5.6), control: point(7.7, 5.9))
        tail.addCurve(to: point(22, -0.2), control1: point(14, 4.6), control2: point(17.4, 2.2))
        tail.addLine(to: point(22, -9))
        tail.closeSubpath()
        return shape.union(tail)
    }
}

/// リアクションの丸。リアクションした人のほうへ、小さな泡が2つ続く
private struct ThoughtShape: Shape {
    let isLeading: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: rect)
        for (x, y, size) in [(11.0, 15.3, 10.0), (17.3, 23.3, 5.0)] {
            let center = CGPoint(x: rect.midX + (isLeading ? -x : x), y: rect.midY + y)
            path = path.union(Path(ellipseIn: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)))
        }
        return path
    }
}

/// 吹き出しの、外側の上の角に乗るリアクション。相手のものは左、自分のものは右に並び、泡もその人のほうへ出る
struct Reactions: View {
    /// 吹き出しの上に空けておく高さ
    static let space: CGFloat = 30
    private static let size: CGFloat = 34, overlap: CGFloat = 4

    let line: Line
    let talk: Talk
    let isMine: Bool
    /// 写真の内側に収める。横に送る写真では、はみ出すと切れてしまう
    var isInside = false
    /// 下の吹き出しを、丸の形にくりぬくための型。背景が何でも、丸の周りがすき間に見える
    var isCut = false

    private var members: [String] {
        let me = Store.shared.myID
        return line.reactions.keys.sorted { a, _ in a != me }
    }

    /// 泡が吹き出しの外へ向くときだけ true。横の時刻を、その分よける
    static func leansOut(_ line: Line, isMine: Bool) -> Bool {
        line.reactions.keys.contains { ($0 == Store.shared.myID) != isMine } && line.reactions.count == 1
    }

    private var shift: CGFloat {
        if isInside { return 8 }
        let count = CGFloat(members.count), width = count * Self.size - (count - 1) * Self.overlap
        // 泡が吹き出しの内側へ向くときは、文字に重ならないように外へずらす
        let isInward = isMine ? members.last == Store.shared.myID : members.first != Store.shared.myID
        return (isInward ? -13 : 3) - (width - Self.size / 2)
    }

    var body: some View {
        HStack(spacing: -Self.overlap) {
            ForEach(members, id: \.self) { member in
                let isMe = member == Store.shared.myID, shape = ThoughtShape(isLeading: !isMe)
                if isCut {
                    shape.fill(.black).stroke(.black, lineWidth: 4).frame(width: Self.size, height: Self.size)
                        .transition(.scale(scale: 0.2, anchor: isMe ? .bottomTrailing : .bottomLeading))
                } else {
                Button { if isMe, let emoji = line.reactions[member] { talk.react(line, emoji) } } label: {
                    Text(line.reactions[member] ?? "")
                        .font(.system(size: 20))
                        .frame(width: Self.size, height: Self.size)
                        .background { shape.fill(isMe ? Color.bubble : Color.partnerBubble) }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .transition(.scale(scale: 0.2, anchor: isMe ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
                }
            }
        }
        .offset(x: isMine ? shift : -shift, y: isInside ? -20 : -27)
    }
}

/// リアクションの丸の所だけ、くりぬく
private struct Reacted: ViewModifier {
    let line: Line
    let talk: Talk
    let isMine: Bool
    var isInside = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: isMine ? .topLeading : .topTrailing) {
                Reactions(line: line, talk: talk, isMine: isMine, isInside: isInside, isCut: true).blendMode(.destinationOut).allowsHitTesting(false).accessibilityHidden(true)
            }
            .compositingGroup()
    }
}

/// 1行分のメッセージ。相手のものは、続けて送られたうちのいちばん下にアイコンが付く。自分のものには付かない
struct MessageRow: View {
    static let faceSize: CGFloat = 32

    let row: TalkRow
    let talk: Talk

    private let store = Store.shared
    @State private var pull: CGFloat = 0
    /// 返信できる所まで引くたびに増える。増えると、一瞬だけふくらむ
    @State private var pops = 0

    private var line: Line { row.last }
    private var isMine: Bool { row.isMine }
    private var isAlbum: Bool { row.lines.count > 1 }
    private var isSelecting: Bool { talk.selection != nil }
    private var isSelected: Bool { talk.selection?.contains(line.id) == true }
    private var isReady: Bool { pull < -Self.replyPull }
    private var hasReactions: Bool { !isAlbum && !line.reactions.isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            if isSelecting {
                Group {
                    if isSelected {
                        QIcon(name: "check-circle", style: .fill, size: 26).foregroundStyle(Color.brand)
                    } else {
                        Circle().strokeBorder(Color(.tertiaryLabel), lineWidth: 2).frame(width: 22, height: 22).frame(width: 26, height: 26)
                    }
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
            sides.allowsHitTesting(!isSelecting)
        }
        .contentShape(.rect)
        .onTapGesture { if isSelecting { talk.toggle(row.lines) } }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var sides: some View {
        HStack(alignment: .bottom, spacing: 5) {
            if isMine {
                Spacer(minLength: 52)
                meta
                content
            } else {
                if row.isLast { Face(person: store.partner, size: Self.faceSize) } else { Color.clear.frame(width: Self.faceSize, height: 1) }
                content
                meta
                Spacer(minLength: 44)
            }
        }
        .offset(x: pull)
        .overlay(alignment: .trailing) { replyMark }
        .gesture(SwipeLeft(isOn: line.isSent && !isSelecting && (!isAlbum || Album.width(row.lines) < 240)) { x in
            if x < -Self.replyPull, !isReady {
                pops += 1
                Haptic.tap()
            }
            pull = x
        } ended: { done in
            if done, isReady { talk.reply(to: line) }
            withAnimation(.spring(duration: 0.35, bounce: 0.3)) { pull = 0 }
        })
        .background(Color.brand.opacity(row.lines.contains { $0.id == talk.flash } ? 0.16 : 0).padding(.horizontal, -10).padding(.vertical, -3))
    }

    private static let replyPull: CGFloat = 54

    private var replyMark: some View {
        let amount = min(1, -pull / Self.replyPull)
        return QIcon(name: "reply", style: .fill, size: 27)
            .foregroundStyle(isReady ? Color.brand : Color.secondary)
            .frame(width: 34, height: 34)
            .animation(.snappy(duration: 0.15), value: isReady)
            .keyframeAnimator(initialValue: 1.0, trigger: pops) { view, scale in view.scaleEffect(scale) } keyframes: { _ in Self.pop(1.45) }
            .opacity(amount)
            .scaleEffect(0.5 + amount * 0.5)
            .offset(x: 42 + pull)
    }

    @KeyframesBuilder<Double> private static func pop(_ peak: Double) -> some Keyframes<Double> {
        KeyframeTrack {
            SpringKeyframe(peak, duration: 0.12, spring: .snappy)
            SpringKeyframe(1, duration: 0.4, spring: .bouncy)
        }
    }

    // MARK: 中身

    private var content: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
            if let from = line.data.from, let room = store.room(from) { origin(room) }
            if !BubbleView.holds(line), let quote = row.quote { QuoteView(quote: quote, isOnColor: false, talk: talk) }
            if isAlbum {
                Album(row: row, talk: talk)
            } else {
                Launched(talk.launch?.id == line.id ? talk.launch : nil) { launch, stretch in
                    BubbleView(row: row, talk: talk, launch: launch, stretch: stretch)
                }
                .modifier(Reacted(line: line, talk: talk, isMine: isMine))
                .opacity(line.isWaiting ? 0.5 : 1)
                .animation(.easeOut(duration: 0.25), value: line.isWaiting)
                .modifier(Held(line: line, row: row, talk: talk))
                .overlay(alignment: isMine ? .topLeading : .topTrailing) { Reactions(line: line, talk: talk, isMine: isMine) }
                .padding(.top, hasReactions ? Reactions.space : 0)
            }
        }
        .keyframeAnimator(initialValue: 1.0, trigger: pops) { view, scale in
            view.scaleEffect(scale, anchor: isMine ? .trailing : .leading)
        } keyframes: { _ in Self.pop(1.05) }
        // まとまった写真は、入るだけの幅を先に取る
        .layoutPriority(isAlbum ? 1 : 0)
    }

    /// 「@」で一緒に送られたもの。押すと、元のルームへ移る
    private func origin(_ room: Room) -> some View {
        Button { Rooms.go(room.id) } label: {
            Text("@\(room.name)より").font(.ui(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 8).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var states: [String] {
        let isRead = !line.isScheduled && row.lines.allSatisfy(\.isSent) && row.time != nil && row.isRead && Prefs.now.showsRead
        return (line.isEdited ? ["編集済み"] : []) + (isRead ? ["既読"] : [])
    }

    private var meta: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 1) {
            HStack(spacing: 3) {
                if row.lines.contains(where: { $0.laterBy != nil }) { mark("bookmark", "あとで返信") }
                if row.lines.contains(where: \.isPinned) { mark("pin", "ピン留め") }
            }
            if !states.isEmpty { Text(states.joined(separator: "・")) }
            if line.isScheduled {
                HStack(spacing: 3) {
                    QIcon(name: "calendar-clock", size: 12)
                    Text(line.sentAt.scheduleLabel)
                }
                .foregroundStyle(Color.brand)
            } else if row.lines.contains(where: { !$0.isSent }) {
                ProgressView().controlSize(.mini).frame(width: 13, height: 13).accessibilityElement().accessibilityLabel("送信中")
            } else if let time = row.time {
                if Prefs.now.showsTime { Text(time).monospacedDigit() }
            }
        }
        .font(.ui(size: 11))
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.bottom, BubbleView.holds(line) && row.isLast ? BubbleShape.tail + 2 : 2)
        // リアクションの泡と重ならないようにする
        .padding(isMine ? .trailing : .leading, hasReactions && Reactions.leansOut(line, isMine: isMine) ? 15 : 0)
    }

    private func mark(_ icon: String, _ label: String) -> some View {
        QIcon(name: icon, style: .fill, size: 13).accessibilityElement().accessibilityLabel(label)
    }
}

/// 相手が文字を打っているあいだの「…」。点が1つずつ弾む
struct TypingRow: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            Face(person: Store.shared.partner, size: MessageRow.faceSize)
            TimelineView(.animation) { time in
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle().fill(Color.partnerBubbleText.opacity(0.45)).frame(width: 8, height: 8).offset(y: -Self.height(time.date, index))
                    }
                }
            }
            .padding(.horizontal, 15)
            .frame(height: 38)
            .padding(.bottom, BubbleShape.tail)
            .background { BubbleShape(isMine: false, hasTail: true, corner: Prefs.now.corner).fill(Color.partnerBubble) }
            Spacer(minLength: 0)
        }
        .accessibilityElement()
        .accessibilityLabel("入力中")
    }

    /// 1.2秒でひと回り。1つが上がって戻ってから、次が上がる
    private static func height(_ date: Date, _ index: Int) -> CGFloat {
        let now = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) - Double(index) * 0.18
        return now > 0 && now < 0.42 ? sin(now / 0.42 * .pi) * 7 : 0
    }
}

/// 返信している相手のメッセージ
private struct QuoteView: View {
    let quote: TalkRow.Quote
    let isOnColor: Bool
    let talk: Talk

    var body: some View {
        Button { if let id = quote.id { talk.jump = id } } label: {
            HStack(spacing: 7) {
                Capsule().fill(isOnColor ? Color.bubbleText.opacity(0.7) : Color.brand).frame(width: 3)
                if let author = quote.author { Face(person: Store.shared.people[author], size: 26) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(quote.name).font(.ui(.caption, .semibold))
                    Text(quote.text).font(.ui(.caption)).lineLimit(2).opacity(0.8)
                }
                .multilineTextAlignment(.leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(quote.name)への返信 \(quote.text)")
    }
}

/// 吹き出しだけ。長押しのメニューでも、同じものを描く
struct BubbleView: View {
    private static let dash = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 4])

    /// しっぽが消える、角がつながる、などの形の変わり方
    private static let change = Animation.spring(duration: 0.38, bounce: 0.25)

    let row: TalkRow
    let talk: Talk
    /// 送った瞬間。入力欄の大きさまで、吹き出しを広げて描く
    var launch: Launch?
    var stretch = 0.0
    @State private var size = CGSize.zero

    private var line: Line { row.last }
    /// 入力欄との大きさの差
    private var spare: CGSize {
        guard let launch, stretch > 0, size.width > 0 else { return .zero }
        return CGSize(width: max(0, launch.field.width - size.width) * stretch, height: max(0, launch.field.height - size.height) * stretch)
    }

    @MainActor static func shape(_ row: TalkRow) -> BubbleShape {
        BubbleShape(isMine: row.isMine, hasTail: row.isLast, corner: Prefs.now.corner, joinsTop: row.joinsTop, joinsBottom: row.joinsBottom)
    }

    /// 吹き出しの中に入れるもの。写真やスタンプは、そのまま置く
    static func holds(_ line: Line) -> Bool { [.text, .file, .voice].contains(line.kind) }

    var body: some View {
        if Self.holds(line) {
            let shape = Self.shape(row), isOnColor = row.isMine && !line.isScheduled
            VStack(alignment: .leading, spacing: 6) {
                if let quote = row.quote { QuoteView(quote: quote, isOnColor: isOnColor, talk: talk) }
                inside(isOnColor: isOnColor)
                if line.kind == .text, Prefs.now.showsLinks, let url = Links.first(in: line.text) { LinkCard(url: url) }
            }
            .offset(x: -spare.width)
            .foregroundStyle(isOnColor ? Color.bubbleText : row.isMine ? Color.primary : Color.partnerBubbleText)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .padding(.bottom, row.isLast ? BubbleShape.tail : 0)
            .background {
                if line.isScheduled {
                    shape.fill(Color.page)
                    shape.fill(Color.brand.opacity(0.08)).overlay { shape.stroke(Color.brand, style: Self.dash) }
                } else {
                    shape.fill(row.isMine ? Color.bubble : Color.partnerBubble).padding(.leading, -spare.width).padding(.vertical, -spare.height / 2)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { if launch != nil { size = $0 } }
            .animation(Self.change, value: [row.isLast, row.joinsTop, row.joinsBottom])
        } else {
            MediaView(line: line, talk: talk)
                .overlay { if line.isScheduled { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.brand, style: Self.dash) } }
        }
    }

    @ViewBuilder private func inside(isOnColor: Bool) -> some View {
        switch line.kind {
        case .file: FileView(line: line, talk: talk)
        case .voice: VoiceView(line: line, isOnColor: isOnColor)
        default: Text(Self.linked(line)).font(.message).tint(isOnColor ? Color.bubbleText : Prefs.now.partnerBubble == nil || row.isMine ? Color.brand : Color.partnerBubbleText)
        }
    }

    /// 文の中のURLと「@ルーム名」を押せるようにする
    private static func linked(_ line: Line) -> AttributedString {
        let text = line.text
        var result = AttributedString(text)
        func link(_ range: Range<String.Index>, _ url: URL, _ style: (inout AttributedSubstring) -> Void) {
            guard let start = AttributedString.Index(range.lowerBound, within: result), let end = AttributedString.Index(range.upperBound, within: result) else { return }
            result[start..<end].link = url
            style(&result[start..<end])
        }
        for hit in Mention.find(in: text, line.data.mentions ?? []) {
            if let url = Rooms.url(hit.mention.room) { link(hit.range, url) { $0.font = .message.weight(.semibold) } }
        }
        guard text.contains("://") || text.contains("www."), let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return result }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["http", "https"].contains(url.scheme), let range = Range(match.range, in: text) else { continue }
            link(range, url) { $0.underlineStyle = .single }
        }
        return result
    }
}

/// まとめて送った写真。横に並べ、入りきらなければ横へ送れる
private struct Album: View {
    private static let height: CGFloat = 180, spacing: CGFloat = 5

    let row: TalkRow
    let talk: Talk

    /// 高さをそろえたときの、1枚の大きさ
    private static func size(_ line: Line) -> CGSize {
        let ratio = max(1, line.data.width ?? 1) / max(1, line.data.height ?? 1)
        return CGSize(width: min(240, max(100, height * ratio)), height: height)
    }

    static func width(_ lines: [Line]) -> CGFloat {
        lines.reduce(0) { $0 + size($1).width } + CGFloat(lines.count - 1) * spacing
    }

    var body: some View {
        let hasReactions = row.lines.contains { !$0.reactions.isEmpty }
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: Self.spacing) {
                    ForEach(row.lines) { line in
                        PhotoTile(line: line, spots: talk.spots, size: Self.size(line)) { talk.open(line) }
                            .modifier(Reacted(line: line, talk: talk, isMine: row.isMine, isInside: true))
                            .opacity(line.isWaiting ? 0.5 : 1)
                            .modifier(Held(line: line, row: row, talk: talk))
                            .overlay(alignment: row.isMine ? .topLeading : .topTrailing) { Reactions(line: line, talk: talk, isMine: row.isMine, isInside: true) }
                            .id(line.id)
                    }
                }
                .padding(.top, hasReactions ? Reactions.space + 4 : 0)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(height: Self.height + (hasReactions ? Reactions.space + 4 : 0))
            .frame(maxWidth: Self.width(row.lines))
            .clipShape(.rect(cornerRadius: hasReactions ? 0 : talk.spots.radius))
            // 大きく開いてめくったら、こちらもその写真まで送っておく。閉じるときに、そこへ戻る
            .onChange(of: talk.spots.hidden, initial: true) {
                if let id = talk.spots.hidden, row.lines.contains(where: { $0.id == id }) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}

/// 左へのスワイプだけを受け取る。縦のスクロールと、右へ払って戻る操作は邪魔しない
private struct SwipeLeft: UIGestureRecognizerRepresentable {
    let isOn: Bool
    let changed: (CGFloat) -> Void
    let ended: (Bool) -> Void

    init(isOn: Bool, changed: @escaping (CGFloat) -> Void, ended: @escaping (Bool) -> Void) {
        self.isOn = isOn
        self.changed = changed
        self.ended = ended
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return speed.x < 0 && abs(speed.x) > abs(speed.y) * 1.4
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.isEnabled = isOn
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { pan.isEnabled = isOn }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .changed:
            let x = min(0, pan.translation(in: pan.view).x)
            // 決まる所を過ぎたら、重くなる
            changed(x < -70 ? -70 + (x + 70) * 0.25 : x)
        case .ended: ended(true)
        case .cancelled, .failed: ended(false)
        default: break
        }
    }
}

extension Date {
    /// 送信予約の時刻。「今日」「明日」も使う
    var scheduleLabel: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return timeLabel }
        if calendar.isDateInTomorrow(self) { return "明日 \(timeLabel)" }
        return "\(listLabel) \(timeLabel)"
    }
}
