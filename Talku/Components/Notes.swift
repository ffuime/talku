import SwiftUI

/// つぶやきの吹き出し。左下に、顔へ向かう丸がつながる
private struct NoteBubbleShape: Shape {
    var scale: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: rect, cornerRadius: min(15 * scale, rect.height / 2), style: .continuous)
        let bump = Path(ellipseIn: CGRect(x: rect.minX + 10.5 * scale, y: rect.maxY - 6.5 * scale, width: 13 * scale, height: 13 * scale))
        return body.union(bump)
    }
}

private struct NoteBubbleLook: ViewModifier {
    var scale: CGFloat = 1

    func body(content: Content) -> some View {
        content.background {
            NoteBubbleShape(scale: scale)
                .fill(Color.noteBubble)
                .overlay {
                    NoteBubbleShape(scale: scale)
                        .stroke(LinearGradient(colors: [.white.opacity(0.32), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
                }
                .overlay(alignment: .bottomLeading) {
                    Circle().fill(Color.noteBubble).frame(width: 5.6 * scale, height: 5.6 * scale).offset(x: 18.5 * scale, y: 13 * scale)
                }
                .compositingGroup()
                .shadow(color: .black.opacity(0.16), radius: 5, y: 1)
        }
    }
}

extension Color {
    static let noteBubble = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x2E3137) : UIColor(hex: 0xFFFFFF) })
}

/// 1人分のつぶやきと顔、名前
struct NoteColumn: View {
    static let faceSize: CGFloat = 74

    let person: Person?
    /// つぶやきがないときに、吹き出しに薄く出す言葉。なければ吹き出しを出さない
    var placeholder: String?
    var name: String
    /// 書く画面へ動いているあいだ。場所は空けたまま、見えなくする
    var isAway = false
    /// 顔の場所が変わったことを伝える
    var moved: (CGRect) -> Void = { _ in }

    var body: some View {
        // 24時間たったら、開いたままでも消えるようにする
        TimelineView(.periodic(from: .now, by: 60)) { time in
            let note = person?.note.flatMap { $0.end > time.date ? $0 : nil }
            let text = note?.text ?? placeholder ?? "", isShort = text.count <= 6
            VStack(spacing: 6) {
                // 1行なら顔の上に乗り、2行からは顔に少し重なる
                VStack(spacing: isShort ? 0 : -9) {
                    bubble(note, isShort: isShort).zIndex(1)
                    Face(person: person, size: Self.faceSize)
                        .overlay(alignment: .bottomTrailing) { if let status = person?.status { StatusBadge(status: status) } }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { moved($0) }
                }
                .opacity(isAway ? 0 : 1)
                Text(name).font(.ui(size: 12.5)).lineLimit(1)
            }
        }
    }

    @ViewBuilder private func bubble(_ note: Note?, isShort: Bool) -> some View {
        if let note {
            bubble(Text(note.text), count: note.text.count, isShort: isShort)
                .overlay(alignment: .topLeading) {
                    if let emoji = note.emoji { Text(emoji).font(.system(size: 21)).offset(x: -8, y: -11) }
                }
        } else if let placeholder {
            bubble(Text(placeholder).foregroundStyle(.secondary), count: placeholder.count, isShort: isShort)
        }
    }

    private func bubble(_ text: Text, count: Int, isShort: Bool) -> some View {
        text
            .font(.ui(size: isShort ? 13.5 : 11.5))
            .multilineTextAlignment(.center)
            .lineLimit(4)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(width: count > 16 ? 118 : 90)
            .frame(minHeight: isShort ? 30 : 38)
            .modifier(NoteBubbleLook())
    }
}

/// 顔の右下に出す、いまの状況
private struct StatusBadge: View {
    let status: Status
    var scale: CGFloat = 1

    var body: some View {
        QIcon(name: status.kind.icon, style: .fill, size: 14 * scale)
            .foregroundStyle(.white)
            .frame(width: 27 * scale, height: 27 * scale)
            .background(Color.brandFill, in: .circle)
            .overlay { Circle().strokeBorder(Color.page, lineWidth: 2.5 * scale) }
            .offset(x: 3 * scale, y: 3 * scale)
            .transition(.scale.combined(with: .opacity))
    }
}

/// つぶやきを書く画面の出し入れ。一覧の顔と吹き出しが、そのまま真ん中へ動いて大きくなる
@MainActor @Observable
final class NoteStage {
    fileprivate(set) var isOpen = false
    /// 一覧での、自分の顔の場所
    @ObservationIgnored var face = CGRect.zero

    func open() { isOpen = true }
}

/// つぶやきを書く画面。自分の顔の上の吹き出しに、そのまま書き込む
struct NoteComposer: View {
    static let placeholder = "いまどう？"
    private static let scale: CGFloat = 1.25

    let stage: NoteStage

    private let store = Store.shared
    @State private var text = ""
    @State private var emoji: String?
    /// 0 なら一覧と同じ場所と大きさ、1 なら真ん中
    @State private var progress: CGFloat = 0
    @State private var isClosing = false
    @State private var isPicking = false
    @FocusState private var isFocused: Bool

    init(stage: NoteStage) {
        self.stage = stage
        let note = Self.saved
        _text = State(initialValue: note?.text ?? "")
        _emoji = State(initialValue: note?.emoji)
    }

    private static var saved: Note? { Store.shared.me?.note.flatMap { $0.end > Date() ? $0 : nil } }
    private var cleanText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isShort: Bool { (text.isEmpty ? Self.placeholder : text).count <= 6 }

    var body: some View {
        GeometryReader { geo in
            // 中身は画面いっぱいに置き、場所を画面の左上から数える。キーボードで余白が変わっても、一覧での場所がずれない
            let edge = geo.safeAreaInsets
            let home = CGPoint(x: stage.face.midX, y: stage.face.midY)
            let rest = CGPoint(x: edge.leading + geo.size.width / 2, y: edge.top + geo.size.height * 0.5 + 20)
            ZStack {
                Color.page
                    .opacity(progress)
                    .onTapGesture { isFocused = true }
                figure
                    .scaleEffect(1 / Self.scale + (1 - 1 / Self.scale) * progress)
                    .position(x: home.x + (rest.x - home.x) * progress, y: home.y + (rest.y - home.y) * progress)
                buttons
                    .padding(edge)
                    .opacity(progress)
            }
            .ignoresSafeArea()
        }
        .tint(Color.primary)
        .onAppear {
            withAnimation(.spring(duration: 0.42, bounce: 0.14)) { progress = 1 }
            isFocused = true
        }
        .onChange(of: text) { if text.count > Note.limit { text = String(text.prefix(Note.limit)) } }
        .sensoryFeedback(.impact, trigger: isPicking) { _, isOn in isOn && Prefs.now.vibrates }
        .sheet(isPresented: $isPicking, onDismiss: { isFocused = true }) {
            EmojiSheet(selected: emoji, canClear: true) { emoji = $0 }
        }
    }

    /// 一覧の NoteColumn と同じ形を、少し大きく描いたもの
    private var figure: some View {
        Face(person: store.me, size: NoteColumn.faceSize * Self.scale)
            .overlay(alignment: .bottomTrailing) { if let status = store.me?.status { StatusBadge(status: status, scale: Self.scale) } }
            .overlay(alignment: .top) {
                bubble.fixedSize().alignmentGuide(.top) { $0[.bottom] - (isShort ? 0 : 9 * Self.scale) }
            }
    }

    private var bubble: some View {
        TextField(Self.placeholder, text: $text, axis: .vertical)
            .font(.ui(size: (isShort ? 13.5 : 11.5) * Self.scale))
            .multilineTextAlignment(.center)
            .lineLimit(1...5)
            .focused($isFocused)
            .tint(Color.brand)
            .padding(.horizontal, 8 * Self.scale)
            .padding(.vertical, 6 * Self.scale)
            .frame(width: (text.count > 16 ? 118 : 90) * Self.scale)
            .frame(minHeight: (isShort ? 30 : 38) * Self.scale)
            .modifier(NoteBubbleLook(scale: Self.scale))
            .overlay(alignment: .topLeading) {
                if let emoji {
                    Button { isPicking = true } label: { Text(emoji).font(.system(size: 21 * Self.scale)) }
                        .buttonStyle(.plain)
                        .offset(x: -8 * Self.scale, y: -11 * Self.scale)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.2), value: text.count > 16)
            .animation(.snappy(duration: 0.2), value: isShort)
            .animation(.snappy(duration: 0.2), value: emoji)
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                isFocused = false
                isPicking = true
            })
            .accessibilityIdentifier("note-text")
            .accessibilityAction(named: "絵文字を選ぶ") { isPicking = true }
    }

    private var buttons: some View {
        VStack {
            HStack {
                round("close", "閉じる") {
                    // 書きかけは残さず、いまのつぶやきに戻してから閉じる
                    text = Self.saved?.text ?? ""
                    emoji = Self.saved?.emoji
                    close()
                }
                Spacer()
                if Self.saved != nil, !isClosing {
                    round("trash", "つぶやきを消す") {
                        store.setNote("", emoji: nil)
                        text = ""
                        emoji = nil
                        close()
                    }
                    .foregroundStyle(.red)
                }
            }
            Spacer()
            HStack {
                Spacer()
                Button {
                    text = cleanText
                    store.setNote(text, emoji: emoji)
                    close()
                } label: {
                    Text("つぶやく").font(.ui(.subheadline, .semibold)).padding(.horizontal, 10).frame(height: 30)
                }
                .buttonStyle(.glassProminent)
                .tint(Color.brandFill)
                .disabled(cleanText.isEmpty && emoji == nil)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private func round(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { QIcon(name: icon, size: 24).frame(width: 44, height: 44).contentShape(.circle) }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(title)
    }

    private func close() {
        guard !isClosing else { return }
        isClosing = true
        isFocused = false
        withAnimation(.spring(duration: 0.38, bounce: 0.1)) { progress = 0 } completion: { stage.isOpen = false }
    }
}
