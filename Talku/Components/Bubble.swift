import SwiftUI

/// トークの吹き出し。しっぽは、続けて送ったうちのいちばん下にだけ付き、角から下へ細く出る
struct BubbleShape: Shape {
    /// しっぽが下へ出る長さ。しっぽのある吹き出しは、その分だけ下に余白を取る
    static let tail: CGFloat = 6

    let isMine: Bool
    let hasTail: Bool

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - (hasTail ? Self.tail : 0))
        let shape = Path(roundedRect: body, cornerRadius: min(19, body.height / 2), style: .continuous)
        guard hasTail else { return shape }
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: isMine ? body.maxX - x : body.minX + x, y: body.maxY + y) }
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

/// リアクションの丸。外側へ、小さな泡が2つ続く
private struct ThoughtShape: Shape {
    let isLeading: Bool
    let hasBubbles: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: rect)
        guard hasBubbles else { return path }
        for (x, y, size) in [(11.0, 15.3, 10.0), (17.3, 23.3, 5.0)] {
            let center = CGPoint(x: rect.midX + (isLeading ? -x : x), y: rect.midY + y)
            path = path.union(Path(ellipseIn: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)))
        }
        return path
    }
}

/// 吹き出しの、相手側の上の角に乗るリアクション
private struct Reactions: View {
    /// 吹き出しの上に空けておく高さ
    static let space: CGFloat = 24
    private static let size: CGFloat = 34

    let line: Line
    let talk: Talk
    let isMine: Bool

    var body: some View {
        // 送った人ではないほうを、外側に置く
        let authors = [line.authorID == "1" ? "2" : "1", line.authorID]
        let members = (isMine ? authors : authors.reversed()).filter { line.reactions[$0] != nil }
        HStack(spacing: -6) {
            ForEach(members, id: \.self) { member in
                let isMe = member == Store.shared.myID, isOuter = member == (isMine ? members.first : members.last)
                let shape = ThoughtShape(isLeading: isMine, hasBubbles: isOuter)
                Button { if isMe, let emoji = line.reactions[member] { talk.react(line, emoji) } } label: {
                    Text(line.reactions[member] ?? "")
                        .font(.system(size: 20))
                        .frame(width: Self.size, height: Self.size)
                        .background {
                            shape.stroke(Color.page, lineWidth: 4)
                            shape.fill(Color.page)
                            shape.fill(isMe ? Color.brandFill : Color.primary.opacity(0.13))
                        }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .zIndex(isOuter ? 1 : 0)
                .transition(.scale(scale: 0.2, anchor: isMine ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
            }
        }
        .offset(x: isMine ? -14 : 14, y: -27)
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
            if x < -Self.replyPull, !isReady { pops += 1 }
            pull = x
        } ended: { done in
            if done, isReady { talk.reply(to: line) }
            withAnimation(.spring(duration: 0.35, bounce: 0.3)) { pull = 0 }
        })
        .sensoryFeedback(.impact, trigger: pops)
        .background(Color.brand.opacity(row.lines.contains { $0.id == talk.flash } ? 0.16 : 0).padding(.horizontal, -10).padding(.vertical, -3))
    }

    private static let replyPull: CGFloat = 54

    private var replyMark: some View {
        let amount = min(1, -pull / Self.replyPull)
        return QIcon(name: "reply", size: 19)
            .foregroundStyle(isReady ? Color.white : Color.secondary)
            .frame(width: 34, height: 34)
            .background(isReady ? Color.brandFill : Color.primary.opacity(0.08), in: .circle)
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
            if !isInBubble, let quote = row.quote { quoteView(quote, onColor: false) }
            if isAlbum {
                Album(row: row, talk: talk)
            } else {
                bubble
                    .contextMenu { MessageMenu(line: line, talk: talk, row: row) }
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

    private var isInBubble: Bool { [.text, .file, .voice].contains(line.kind) }

    @ViewBuilder private var bubble: some View {
        if isInBubble {
            let shape = BubbleShape(isMine: isMine, hasTail: row.isLast), isOnColor = isMine && !line.isScheduled
            VStack(alignment: .leading, spacing: 6) {
                if let quote = row.quote { quoteView(quote, onColor: isOnColor) }
                inside(isOnColor: isOnColor)
            }
            .foregroundStyle(isOnColor ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .padding(.bottom, row.isLast ? BubbleShape.tail : 0)
            .background {
                if line.isScheduled {
                    shape.fill(Color.brand.opacity(0.08)).overlay { shape.stroke(Color.brand, style: Self.dash) }
                } else {
                    shape.fill(isMine ? Color.brandFill : Color.primary.opacity(0.09))
                }
            }
            .contentShape(.contextMenuPreview, shape)
        } else {
            MediaView(line: line, talk: talk)
                .overlay { if line.isScheduled { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.brand, style: Self.dash) } }
                .contentShape(.contextMenuPreview, .rect(cornerRadius: 18))
        }
    }

    private static let dash = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 4])

    @ViewBuilder private func inside(isOnColor: Bool) -> some View {
        switch line.kind {
        case .file: FileView(line: line, talk: talk)
        case .voice: VoiceView(line: line, isOnColor: isOnColor)
        default: Text(Self.linked(line.text)).font(.ui(.body)).tint(isOnColor ? Color.white : Color.brand)
        }
    }

    /// 文の中のURLを押せるようにする
    private static func linked(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard text.contains("://") || text.contains("www."), let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return result }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["http", "https"].contains(url.scheme), let range = Range(match.range, in: text),
                  let start = AttributedString.Index(range.lowerBound, within: result), let end = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[start..<end].link = url
            result[start..<end].underlineStyle = .single
        }
        return result
    }

    private func quoteView(_ quote: TalkRow.Quote, onColor: Bool) -> some View {
        Button { if let id = quote.id { talk.jump = id } } label: {
            HStack(spacing: 7) {
                Capsule().fill(onColor ? Color.white.opacity(0.7) : Color.brand).frame(width: 3)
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

    private var meta: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 1) {
            HStack(spacing: 3) {
                if row.lines.contains(where: { $0.laterBy != nil }) { mark("bookmark", "あとで返信") }
                if row.lines.contains(where: \.isPinned) { mark("pin", "ピン留め") }
            }
            if line.isEdited { Text("編集済み") }
            if line.isScheduled {
                HStack(spacing: 3) {
                    QIcon(name: "calendar-clock", size: 12)
                    Text(line.sentAt.scheduleLabel)
                }
                .foregroundStyle(Color.brand)
            } else if row.lines.contains(where: { !$0.isSent }) {
                QIcon(name: "clock", size: 13).accessibilityElement().accessibilityLabel("送信待ち")
            } else if let time = row.time {
                if row.isRead { Text("既読") }
                Text(time).monospacedDigit()
            }
        }
        .font(.ui(size: 11))
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.bottom, isInBubble && row.isLast ? BubbleShape.tail + 2 : 2)
        // リアクションの泡と重ならないようにする
        .padding(isMine ? .trailing : .leading, hasReactions ? 15 : 0)
    }

    private func mark(_ icon: String, _ label: String) -> some View {
        QIcon(name: icon, style: .fill, size: 13).accessibilityElement().accessibilityLabel(label)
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
                            .contentShape(.contextMenuPreview, .rect(cornerRadius: talk.spots.radius))
                            .contextMenu { MessageMenu(line: line, talk: talk, row: row) }
                            .overlay(alignment: row.isMine ? .topLeading : .topTrailing) {
                                // はみ出すと切れるので、写真の内側へ寄せる
                                Reactions(line: line, talk: talk, isMine: row.isMine).offset(x: row.isMine ? 22 : -22)
                            }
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

/// 長押しのメニュー
struct MessageMenu: View {
    let line: Line
    let talk: Talk
    let row: TalkRow

    private let store = Store.shared
    private var isMine: Bool { row.isMine }
    private var hasTree: Bool { row.trees.contains(line.id) }
    private var canUnsend: Bool { row.unsendable.contains(line.id) }

    var body: some View {
        if line.isScheduled { scheduled } else if line.isSent { sent } else { waiting }
    }

    @ViewBuilder private var sent: some View {
        ControlGroup {
            ForEach(Emoji.quick, id: \.self) { emoji in
                Button { talk.react(line, emoji) } label: { Image(uiImage: Emoji.image(emoji)).accessibilityLabel(emoji) }
            }
            Button { talk.sheet = .emoji(line) } label: { Label("ほかの絵文字", image: "q-smile-plus") }
        }
        .controlGroupStyle(.palette)
        // 選んだら、メニューごと閉じる
        .menuActionDismissBehavior(.enabled)

        Section {
            // 返信するだけなら、階層にしない
            if isMine, !hasTree {
                replyButton("返信")
            } else {
                Menu {
                    replyButton("返信する")
                    if !isMine {
                        Button { talk.setLater(line, line.laterBy == nil) } label: {
                            Label(line.laterBy == nil ? "あとで返信としてマーク" : "マークを外す", image: "q-bookmark")
                        }
                    }
                    if hasTree { Button { talk.sheet = .tree(line.id) } label: { Label("返信ツリー", image: "q-thread") } }
                } label: {
                    Label("返信", image: "q-reply")
                }
            }
            if isMine, line.kind == .text { editButton }
            Button { talk.setPinned(line, !line.isPinned) } label: {
                line.isPinned ? Label("ピン留めを外す", image: "q-pin-off") : Label("ピン留め", image: "q-pin")
            }
            copyButton
            Button { withAnimation { talk.selection = Set(row.lines.map(\.id)) } } label: { Label("選択", image: "q-cursor") }
        }
        Section {
            Button(role: .destructive) { talk.hide([line.id]) } label: { Label("自分の画面から削除", image: "q-trash") }.tint(.red)
            if canUnsend { Button(role: .destructive) { talk.unsend(line) } label: { Label("送信取消", image: "q-undo") }.tint(.red) }
        }
    }

    @ViewBuilder private var scheduled: some View {
        Section {
            Button { if let message = store.message(line.id) { store.reschedule(message, to: nil) } } label: { Label("今すぐ送信", image: "q-send") }
            Button { talk.sheet = .schedule(line) } label: { Label("時刻を変更", image: "q-calendar-clock") }
            if line.kind == .text { editButton }
            copyButton
        }
        Section {
            Button(role: .destructive) { talk.unsend(line) } label: { Label("送信予約を削除", image: "q-trash") }.tint(.red)
        }
    }

    @ViewBuilder private var waiting: some View {
        copyButton
        Button(role: .destructive) { talk.unsend(line) } label: { Label("送信取消", image: "q-undo") }.tint(.red)
    }

    private func replyButton(_ title: String) -> some View {
        Button { talk.reply(to: line) } label: { Label(title, image: "q-reply") }
    }

    private var editButton: some View {
        Button { talk.edit(line) } label: { Label("編集", image: "q-pencil") }
    }

    @ViewBuilder private var copyButton: some View {
        switch line.kind {
        case .text:
            Button { UIPasteboard.general.string = line.text } label: { Label("コピー", image: "q-copy") }
        case .image:
            Button {
                Task { if let key = line.data.key, let image = await Files.image(key, maxPixel: 2048) { UIPasteboard.general.image = image } }
            } label: { Label("コピー", image: "q-copy") }
        default: EmptyView()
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
