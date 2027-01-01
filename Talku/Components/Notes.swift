import SwiftUI

/// つぶやきの吹き出し。左下に、顔へ向かう丸がつながる
private struct NoteBubbleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: rect, cornerRadius: min(25, rect.height / 2), style: .continuous)
        let bump = Path(ellipseIn: CGRect(x: rect.minX + 19, y: rect.maxY - 13, width: 23, height: 23))
        return body.union(bump)
    }
}

/// 1人分のつぶやきと顔、名前
struct NoteColumn: View {
    static let bubbleWidth: CGFloat = 156

    let person: Person?
    /// つぶやきがないときに、吹き出しに薄く出す言葉。なければ吹き出しを出さない
    var placeholder: String?
    var name: String
    var faceSize: CGFloat = 124

    var body: some View {
        // 24時間たったら、開いたままでも消えるようにする
        TimelineView(.periodic(from: .now, by: 60)) { time in
            let note = person?.note.flatMap { $0.end > time.date ? $0 : nil }
            VStack(spacing: 12) {
                VStack(spacing: -16) {
                    bubble(note)
                        .frame(maxWidth: .infinity, minHeight: 66, alignment: .bottom)
                        .zIndex(1)
                    Face(person: person, size: faceSize)
                        .overlay(alignment: .bottomTrailing) { statusBadge }
                }
                Text(name).font(.body).lineLimit(1)
            }
        }
    }

    @ViewBuilder private func bubble(_ note: Note?) -> some View {
        if let note {
            bubble(Text(note.text), isLong: note.text.count > 16)
                .overlay(alignment: .topLeading) {
                    if let emoji = note.emoji {
                        Text(emoji).font(.system(size: note.text.isEmpty ? 34 : 28)).offset(x: -9, y: -13)
                    }
                }
        } else if let placeholder {
            bubble(Text(placeholder).foregroundStyle(.secondary), isLong: false)
        }
    }

    private func bubble(_ text: Text, isLong: Bool) -> some View {
        text
            .font(.system(size: isLong ? 14 : 16))
            .multilineTextAlignment(.center)
            .lineLimit(4)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(width: Self.bubbleWidth)
            .frame(minHeight: 62)
            .background {
                NoteBubbleShape()
                    .fill(Color.noteBubble)
                    .overlay {
                        NoteBubbleShape().stroke(LinearGradient(colors: [.white.opacity(0.32), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
                    .overlay(alignment: .bottomLeading) {
                        Circle().fill(Color.noteBubble).frame(width: 10, height: 10).offset(x: 32, y: 23)
                    }
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.14), radius: 7, y: 2)
            }
    }

    @ViewBuilder private var statusBadge: some View {
        if let status = person?.status {
            QIcon(name: status.kind.icon, style: .fill, size: 20)
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.brandFill, in: .circle)
                .overlay { Circle().strokeBorder(Color(.systemBackground), lineWidth: 3) }
                .transition(.scale.combined(with: .opacity))
        }
    }
}

extension Color {
    static let noteBubble = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x2E3137) : UIColor(hex: 0xFFFFFF) })
}

/// いまの状況をワンタップで知らせる列。もう一度押すと終わる
struct StatusChips: View {
    private let store = Store.shared
    @State private var isNaming = false
    @State private var label = ""

    var body: some View {
        let now = store.me?.status
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: 8) {
                    ForEach(StatusKind.allCases) { kind in
                        chip(kind, isOn: now?.kind == kind, title: now?.kind == kind ? now?.title ?? kind.title : kind.title)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .sensoryFeedback(.selection, trigger: now?.id)
        .alert("いまの状況", isPresented: $isNaming) {
            TextField("映画", text: $label)
            Button("始める") {
                let text = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10))
                if !text.isEmpty { store.startStatus(.other, label: text) }
            }
            Button("キャンセル", role: .cancel) {}
        }
    }

    private func chip(_ kind: StatusKind, isOn: Bool, title: String) -> some View {
        Button {
            if isOn, let id = store.me?.status?.id {
                Task { await store.endStatus(id) }
            } else if kind == .other {
                label = ""
                isNaming = true
            } else {
                store.startStatus(kind)
            }
        } label: {
            HStack(spacing: 6) {
                QIcon(name: kind.icon, style: isOn ? .fill : .outline, size: 18)
                Text(title).font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(isOn ? .regular.tint(Color.brandFill).interactive() : .regular.interactive(), in: .capsule)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// つぶやきを書くシート
struct NoteSheet: View {
    private static let emojis = ["😊", "😂", "🥰", "😍", "😘", "🥺", "😭", "😢", "😴", "🥱", "😪", "😮‍💨", "😤", "😡", "😱", "🤯",
                                 "😳", "🤔", "😎", "🤩", "🥳", "😇", "🤒", "🤧", "😋", "🫠", "🙃", "😶", "🔥", "✨", "❤️", "💔"]

    private let store = Store.shared
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var emoji: String?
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
            ScrollView {
                VStack(spacing: 22) {
                    HStack(spacing: 10) {
                        if let emoji { Text(emoji).font(.system(size: 30)) }
                        TextField("いまどんな感じ？", text: $text, axis: .vertical)
                            .font(.title3)
                            .lineLimit(1...4)
                            .focused($isFocused)
                            .accessibilityIdentifier("note-text")
                        Text("\(text.count)/\(Note.limit)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 24))

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 6) {
                        ForEach(Self.emojis, id: \.self) { item in
                            Button { emoji = emoji == item ? nil : item } label: {
                                Text(item)
                                    .font(.system(size: 28))
                                    .frame(maxWidth: .infinity, minHeight: 42)
                                    .background(Color.brand.opacity(emoji == item ? 0.25 : 0), in: .rect(cornerRadius: 12))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(emoji == item ? .isSelected : [])
                        }
                    }
                }
                .padding(16)
            }
            .tint(Color.brand)
            .onChange(of: text) { if text.count > Note.limit { text = String(text.prefix(Note.limit)) } }
            .onAppear { isFocused = true }
            .navigationTitle("つぶやき")
            .navigationBarTitleDisplayMode(.inline)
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
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ConfirmButton(title: "つぶやく") {
                        store.setNote(cleanText, emoji: emoji)
                        dismiss()
                    }
                    .disabled(cleanText.isEmpty && emoji == nil)
                }
            }
        }
        .tint(Color.primary)
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemBackground))
    }
}
