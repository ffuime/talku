import SwiftUI

/// Qicons のアイコン
struct QIcon: View {
    enum Style: String { case outline = "", fill = "-fill", duotone = "-duotone" }

    let name: String
    var style = Style.outline
    var size: CGFloat = 24

    var body: some View {
        Image("q-\(name)\(style.rawValue)")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 人の顔。写真がなければ、選んだアイコン
struct Face: View {
    let person: Person?
    var size: CGFloat = 32
    @State private var loaded: (hash: String, image: UIImage)?

    private var image: UIImage? {
        guard let hash = person?.photo else { return nil }
        return Faces.cached(hash) ?? (loaded?.hash == hash ? loaded?.image : nil)
    }

    var body: some View {
        let tint = person?.color ?? .gray
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                QIcon(name: person?.icon ?? "user", style: .fill, size: size * 0.6).foregroundStyle(tint.color)
            }
        }
        .frame(width: size, height: size)
        .background(tint.color.opacity(0.2))
        .background(Color.page)
        .clipShape(.circle)
        .accessibilityHidden(true)
        .task(id: person?.photo) {
            guard let hash = person?.photo, let image = await Faces.load(hash) else { return }
            loaded = (hash, image)
        }
    }
}

/// トークルームのアイコン
struct RoomIcon: View {
    let icon: String
    let tint: Tint
    var size: CGFloat = 48

    var body: some View {
        QIcon(name: icon, style: .duotone, size: size * 0.56)
            .foregroundStyle(tint.color)
            .frame(width: size, height: size)
            .background(tint.color.opacity(0.16), in: .rect(cornerRadius: size * 0.3))
    }
}

/// 横いっぱいに広げない、画面の主役のボタン
struct MainButton: View {
    let title: String
    var icon: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { QIcon(name: icon, size: 22) }
                Text(title)
            }
            .font(.ui(.headline))
            .frame(width: 184, height: 38)
        }
        .buttonStyle(.glassProminent)
        .tint(Color.brandFill)
    }
}

/// 枠のない、文字だけの小さなボタン
struct TextButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.ui(.subheadline, .medium))
                .padding(.horizontal, 10)
                .frame(minHeight: 40)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
    }
}

/// ツールバーの決定ボタン。色の付いた面に白いチェック
struct ConfirmButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(title, image: "q-check") }
            .buttonStyle(.glassProminent)
            .tint(Color.brandFill)
    }
}

/// シートの左上の閉じるボタン
struct CloseButton: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(action: action) { Label("閉じる", image: "q-close") }
        }
    }
}

/// 設定などの行
struct RowLabel: View {
    let title: String
    let icon: String

    var body: some View {
        Label {
            Text(title).foregroundStyle(Color.primary)
        } icon: {
            QIcon(name: icon, size: 22).foregroundStyle(Color.brand)
        }
    }
}

struct IconGrid: View {
    let icons: [String]
    let style: QIcon.Style
    let tint: Tint
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 8) {
            ForEach(icons, id: \.self) { icon in
                Button { selection = icon } label: {
                    QIcon(name: icon, style: style, size: 26)
                        .foregroundStyle(selection == icon ? tint.color : Color.secondary)
                        .frame(width: 48, height: 48)
                        .background(tint.color.opacity(selection == icon ? 0.2 : 0), in: .rect(cornerRadius: 12))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(IconCatalog.names[icon] ?? icon)
                .accessibilityAddTraits(selection == icon ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// 検索できるアイコンの一覧
struct IconSearchGrid: View {
    @Binding var search: String
    let tint: Tint
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 10) {
            QIcon(name: "search", size: 20).foregroundStyle(.secondary)
            TextField("アイコンを検索", text: $search).autocorrectionDisabled().submitLabel(.search)
        }
        let icons = IconCatalog.search(search)
        if icons.isEmpty {
            Text("見つかりませんでした").foregroundStyle(.secondary)
        } else {
            IconGrid(icons: icons, style: .duotone, tint: tint, selection: $selection)
                .frame(minHeight: search.isEmpty ? nil : 320, alignment: .top)
                .listRowSeparator(.hidden, edges: .bottom)
        }
    }
}

struct TintGrid: View {
    @Binding var selection: Tint

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 8) {
            ForEach(Tint.allCases) { tint in
                Button { selection = tint } label: {
                    Circle()
                        .fill(tint.color)
                        .frame(width: 32, height: 32)
                        .padding(5)
                        .overlay { Circle().strokeBorder(tint.color, lineWidth: selection == tint ? 2.5 : 0) }
                        .frame(width: 48, height: 48)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tint.label)
                .accessibilityAddTraits(selection == tint ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

extension Binding {
    /// 値があるあいだ true。false にすると値を消す
    func isPresent<T>() -> Binding<Bool> where Value == T? {
        Binding<Bool> { wrappedValue != nil } set: { if !$0 { wrappedValue = nil } }
    }
}
