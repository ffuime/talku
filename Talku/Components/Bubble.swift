import SwiftUI

/// トークの吹き出し。しっぽは、続けて送ったうちのいちばん下にだけ付く
struct BubbleShape: Shape {
    static let tail: CGFloat = 7

    let isMine: Bool
    let hasTail: Bool

    /// しっぽの分の余白は、しっぽがなくても空けておく。続けて送ったときに、端がそろう
    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX + (isMine ? 0 : Self.tail), y: rect.minY, width: rect.width - Self.tail, height: rect.height)
        let shape = Path(roundedRect: body, cornerRadius: min(19, body.height / 2), style: .continuous)
        guard hasTail else { return shape }
        var tail = Path()
        let edge = isMine ? body.maxX : body.minX, out: CGFloat = isMine ? 1 : -1, bottom = body.maxY
        tail.move(to: CGPoint(x: edge, y: bottom - 22))
        tail.addQuadCurve(to: CGPoint(x: edge + out * Self.tail, y: bottom), control: CGPoint(x: edge, y: bottom - 5))
        tail.addQuadCurve(to: CGPoint(x: edge - out * 14, y: bottom - 2), control: CGPoint(x: edge - out * 4, y: bottom + 1))
        tail.addLine(to: CGPoint(x: edge - out * 14, y: bottom - 22))
        tail.closeSubpath()
        return shape.union(tail)
    }
}

/// 1件のメッセージ。相手のものは、続けて送られたうちのいちばん下にアイコンが付く。自分のものには付かない
struct MessageRow: View {
    static let faceSize: CGFloat = 32

    let line: Line
    let talk: Talk
    let isMine: Bool
    let isLast: Bool
    /// 吹き出しの横に出す時刻。続きの途中では出さない
    let time: String?
    let isRead: Bool
    /// 返信している相手のメッセージ
    let quote: Quote?
    let hasTree: Bool
    let canUnsend: Bool

    struct Quote: Equatable {
        let id: String?
        let name: String
        let text: String
    }

    private let store = Store.shared
    @State private var pull: CGFloat = 0

    private var isSelecting: Bool { talk.selection != nil }
    private var isSelected: Bool { talk.selection?.contains(line.id) == true }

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
            row.allowsHitTesting(!isSelecting)
        }
        .contentShape(.rect)
        .onTapGesture { if isSelecting { talk.toggle(line) } }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var row: some View {
        HStack(alignment: .bottom, spacing: 3) {
            if isMine {
                Spacer(minLength: 52)
                meta
                content
            } else {
                if isLast { Face(person: store.partner, size: Self.faceSize) } else { Color.clear.frame(width: Self.faceSize, height: 1) }
                content
                meta
                Spacer(minLength: 44)
            }
        }
        .offset(x: pull)
        .overlay(alignment: .trailing) {
            QIcon(name: "reply", size: 22)
                .foregroundStyle(pull < -Self.replyPull ? Color.brand : Color.secondary)
                .opacity(min(1, -pull / Self.replyPull))
                .scaleEffect(min(1, 0.6 - pull / Self.replyPull * 0.4))
                .offset(x: 34 + pull)
        }
        .gesture(SwipeLeft(isOn: line.isSent && !isSelecting) { pull = $0 } ended: { done in
            if done, pull < -Self.replyPull { talk.reply(to: line) }
            withAnimation(.snappy(duration: 0.25)) { pull = 0 }
        })
        .sensoryFeedback(.impact, trigger: pull < -Self.replyPull) { _, isOn in isOn }
        .background(Color.brand.opacity(talk.flash == line.id ? 0.16 : 0).padding(.horizontal, -10).padding(.vertical, -3))
    }

    private static let replyPull: CGFloat = 54

    // MARK: 中身

    private var content: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
            if !isInBubble, let quote { quoteView(quote, onColor: false).padding(isMine ? .trailing : .leading, BubbleShape.tail) }
            bubble
                .contextMenu { MessageMenu(line: line, talk: talk, isMine: isMine, hasTree: hasTree, canUnsend: canUnsend) }
            if !line.reactions.isEmpty { reactions }
        }
    }

    private var isInBubble: Bool { [.text, .file, .voice].contains(line.kind) }

    @ViewBuilder private var bubble: some View {
        if isInBubble {
            let shape = BubbleShape(isMine: isMine, hasTail: isLast), isOnColor = isMine && !line.isScheduled
            VStack(alignment: .leading, spacing: 6) {
                if let quote { quoteView(quote, onColor: isOnColor) }
                inside(isOnColor: isOnColor)
            }
            .foregroundStyle(isOnColor ? Color.white : Color.primary)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .padding(isMine ? .trailing : .leading, BubbleShape.tail)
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
                .padding(isMine ? .trailing : .leading, BubbleShape.tail)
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

    private func quoteView(_ quote: Quote, onColor: Bool) -> some View {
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

    private var reactions: some View {
        HStack(spacing: 4) {
            ForEach(line.reactions.sorted { $0.key < $1.key }, id: \.key) { member, emoji in
                let isMe = member == store.myID
                Button { if isMe { withAnimation(.snappy) { talk.react(line, emoji) } } } label: {
                    Text(emoji)
                        .font(.system(size: 15))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(isMe ? Color.brand.opacity(0.2) : Color.primary.opacity(0.09), in: .capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(isMine ? .trailing : .leading, BubbleShape.tail)
        .transition(.scale.combined(with: .opacity))
    }

    private var meta: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 1) {
            HStack(spacing: 3) {
                if line.laterBy != nil { mark("bookmark", "あとで返信") }
                if line.isPinned { mark("pin", "ピン留め") }
            }
            if line.isEdited { Text("編集済み") }
            if line.isScheduled {
                HStack(spacing: 3) {
                    QIcon(name: "calendar-clock", size: 12)
                    Text(line.sentAt.scheduleLabel)
                }
                .foregroundStyle(Color.brand)
            } else if !line.isSent {
                QIcon(name: "clock", size: 13).accessibilityElement().accessibilityLabel("送信待ち")
            } else if let time {
                if isRead { Text("既読") }
                Text(time).monospacedDigit()
            }
        }
        .font(.ui(size: 11))
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.bottom, 2)
        .padding(.horizontal, 2)
    }

    private func mark(_ icon: String, _ label: String) -> some View {
        QIcon(name: icon, style: .fill, size: 13).accessibilityElement().accessibilityLabel(label)
    }
}

/// 長押しのメニュー
private struct MessageMenu: View {
    let line: Line
    let talk: Talk
    let isMine: Bool
    let hasTree: Bool
    let canUnsend: Bool

    private let store = Store.shared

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
            Button { withAnimation { talk.selection = [line.id] } } label: { Label("選択", image: "q-cursor") }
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
