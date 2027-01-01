import SwiftUI

/// トークの吹き出し。しっぽは、下のアイコンへ向けて付く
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

/// 1件のメッセージ。続けて送ったうちの、いちばん下にだけアイコンとしっぽが付く
struct MessageRow: View {
    static let faceSize: CGFloat = 32

    let message: Message
    let person: Person?
    let isMine: Bool
    let isLast: Bool
    /// 吹き出しの横に出す時刻。続きの途中では出さない
    let time: String?
    let isRead: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            if isMine {
                Spacer(minLength: 44)
                meta
                bubble
                face
            } else {
                face
                bubble
                meta
                Spacer(minLength: 44)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var bubble: some View {
        Text(message.text)
            .font(.body)
            .foregroundStyle(isMine ? Color.white : Color.primary)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .padding(isMine ? .trailing : .leading, BubbleShape.tail)
            .background(isMine ? Color.brandFill : Color.primary.opacity(0.09), in: BubbleShape(isMine: isMine, hasTail: isLast))
            .contentShape(.contextMenuPreview, BubbleShape(isMine: isMine, hasTail: isLast))
            .contextMenu {
                Button { UIPasteboard.general.string = message.text } label: { Label("コピー", image: "q-copy") }
            }
    }

    @ViewBuilder private var face: some View {
        if isLast { Face(person: person, size: Self.faceSize) } else { Color.clear.frame(width: Self.faceSize, height: 1) }
    }

    @ViewBuilder private var meta: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 0) {
            if message.isWaiting {
                QIcon(name: "clock", size: 13).accessibilityElement().accessibilityLabel("送信待ち")
            } else if let time {
                if isRead { Text("既読") }
                Text(time).monospacedDigit()
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.bottom, 2)
        .padding(.horizontal, 2)
    }
}
