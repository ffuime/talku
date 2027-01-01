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
                        .overlay(alignment: .bottomTrailing) { statusBadge }
                }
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

    @ViewBuilder private var statusBadge: some View {
        if let status = person?.status {
            QIcon(name: status.kind.icon, style: .fill, size: 14)
                .foregroundStyle(.white)
                .frame(width: 27, height: 27)
                .background(Color.brandFill, in: .circle)
                .overlay { Circle().strokeBorder(Color.page, lineWidth: 2.5) }
                .offset(x: 3, y: 3)
                .transition(.scale.combined(with: .opacity))
        }
    }
}

/// つぶやきを書く画面。自分の顔の上の吹き出しに、そのまま書き込む
struct NoteComposer: View {
    private static let scale: CGFloat = 1.25

    private let store = Store.shared
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var emoji: String?
    @State private var isPicking = false
    @FocusState private var isFocused: Bool
    private let hasNote: Bool

    init() {
        let note = Store.shared.me?.note.flatMap { $0.end > Date() ? $0 : nil }
        _text = State(initialValue: note?.text ?? "")
        _emoji = State(initialValue: note?.emoji)
        hasNote = note != nil
    }

    private var cleanText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(spacing: -11) {
                bubble.zIndex(1)
                Face(person: store.me, size: NoteColumn.faceSize * Self.scale)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.page)
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Spacer()
                    Button {
                        store.setNote(cleanText, emoji: emoji)
                        dismiss()
                    } label: {
                        Text("つぶやく").font(.ui(.subheadline, .semibold)).padding(.horizontal, 10).frame(height: 30)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Color.brandFill)
                    .disabled(cleanText.isEmpty && emoji == nil)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .toolbar {
                CloseButton { dismiss() }
                if hasNote {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            store.setNote("", emoji: nil)
                            dismiss()
                        } label: {
                            Label("つぶやきを消す", image: "q-trash")
                        }
                        .tint(.red)
                    }
                }
            }
        }
        .tint(Color.primary)
        .onAppear { isFocused = true }
        .onChange(of: text) { if text.count > Note.limit { text = String(text.prefix(Note.limit)) } }
        .sensoryFeedback(.impact, trigger: isPicking) { _, isOn in isOn }
        .sheet(isPresented: $isPicking, onDismiss: { isFocused = true }) {
            EmojiSheet(selected: emoji, canClear: true) { emoji = $0 }
        }
    }

    private var bubble: some View {
        TextField("いまどんな感じ？", text: $text, axis: .vertical)
            .font(.ui(size: 14.5))
            .multilineTextAlignment(.center)
            .lineLimit(1...5)
            .focused($isFocused)
            .tint(Color.brand)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(width: text.count > 16 ? 148 : 120)
            .frame(minHeight: 50)
            .modifier(NoteBubbleLook(scale: Self.scale))
            .overlay(alignment: .topLeading) {
                if let emoji {
                    Button { isPicking = true } label: { Text(emoji).font(.system(size: 27)) }
                        .buttonStyle(.plain)
                        .offset(x: -11, y: -15)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.2), value: text.count > 16)
            .animation(.snappy(duration: 0.2), value: emoji)
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                isFocused = false
                isPicking = true
            })
            .accessibilityIdentifier("note-text")
            .accessibilityAction(named: "絵文字を選ぶ") { isPicking = true }
    }
}
