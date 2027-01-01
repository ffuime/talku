import SwiftUI

@MainActor enum Emoji {
    /// 長押しのメニューにすぐ出すもの
    static let quick = ["❤️", "👍", "😂", "🥺", "😮", "🎉"]

    static let sections: [(title: String, items: [String])] = [
        ("顔", range(0x1F600...0x1F644) + range(0x1F970...0x1F97A) + range(0x1F910...0x1F917) + range(0x1F920...0x1F92F) + range(0x1FAE0...0x1FAE8)),
        ("気持ち", ["❤️", "🩷", "🧡", "💛", "💚", "💙", "🩵", "💜", "🤎", "🖤", "🤍", "💔", "❤️‍🔥", "💕", "💞", "💓", "💗", "💖", "💘", "💝",
                 "💯", "💢", "💥", "💫", "💦", "💤", "✨", "🔥", "🎉", "🎊"]),
        ("手", range(0x1F446...0x1F450) + range(0x1F918...0x1F91F) + range(0x1F64B...0x1F64F) + ["✌️", "☝️", "✊", "💪", "👀"]),
        ("いきもの", range(0x1F400...0x1F43E) + range(0x1F980...0x1F9AE)),
        ("たべもの", range(0x1F345...0x1F37F) + range(0x1F950...0x1F96F)),
        ("自然", range(0x1F300...0x1F320) + range(0x1F330...0x1F344)),
        ("あそび", range(0x1F380...0x1F393) + range(0x1F3A0...0x1F3CA)),
        ("おでかけ", range(0x1F3E0...0x1F3F0) + range(0x1F680...0x1F6C5)),
    ]

    private static func range(_ codes: ClosedRange<UInt32>) -> [String] {
        codes.compactMap(Unicode.Scalar.init).filter(\.properties.isEmojiPresentation).map(String.init)
    }

    private static var images: [String: UIImage] = [:]

    /// メニューの中に並べるための絵
    static func image(_ emoji: String) -> UIImage {
        if let hit = images[emoji] { return hit }
        let text = NSAttributedString(string: emoji, attributes: [.font: UIFont.systemFont(ofSize: 26)])
        let image = UIGraphicsImageRenderer(size: text.size()).image { _ in text.draw(at: .zero) }.withRenderingMode(.alwaysOriginal)
        images[emoji] = image
        return image
    }
}

/// 絵文字を選ぶシート
struct EmojiSheet: View {
    var selected: String?
    /// 選ばれているときに、外すボタンを出す
    var canClear = false
    let pick: (String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 6) {
                    ForEach(Emoji.sections, id: \.title) { section in
                        Section {
                            ForEach(section.items, id: \.self) { emoji in
                                Button {
                                    pick(emoji)
                                    dismiss()
                                } label: {
                                    Text(emoji)
                                        .font(.system(size: 29))
                                        .frame(maxWidth: .infinity, minHeight: 42)
                                        .background(Color.brand.opacity(selected == emoji ? 0.25 : 0), in: .rect(cornerRadius: 12))
                                        .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            Text(section.title)
                                .font(.ui(.subheadline, .semibold))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 10)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 20)
            }
            .navigationTitle("絵文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CloseButton { dismiss() }
                if canClear, selected != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            pick(nil)
                            dismiss()
                        } label: {
                            Label("絵文字を外す", image: "q-trash")
                        }
                        .tint(.red)
                    }
                }
            }
        }
        .tint(Color.primary)
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.page)
    }
}
