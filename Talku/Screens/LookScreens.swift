import SwiftUI

struct ThemeScreen: View {
    @Bindable private var look = Look.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Picker("外観", selection: $look.mode) {
                    ForEach(Look.Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 300)
                grid("ライト", Theme.light, scheme: .light, selection: $look.lightID)
                grid("ダーク", Theme.dark, scheme: .dark, selection: $look.darkID)
            }
            .padding(16)
        }
        .background(Color.group)
        .navigationTitle("テーマ")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func grid(_ title: String, _ themes: [Theme], scheme: ColorScheme, selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.ui(.headline)).padding(.leading, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
                ForEach(themes) { theme in
                    let isOn = selection.wrappedValue == theme.id
                    Button { withAnimation { selection.wrappedValue = theme.id } } label: {
                        VStack(spacing: 7) {
                            ThemePreview(theme: theme, isDark: scheme == .dark)
                                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(isOn ? Color.brand : Color.primary.opacity(0.12), lineWidth: isOn ? 3 : 1) }
                            Text(theme.name).font(.ui(.footnote, isOn ? .semibold : .regular))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.name)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }
}

/// トークの小さな見本
private struct ThemePreview: View {
    let theme: Theme
    let isDark: Bool

    var body: some View {
        let gray = (isDark ? Color.white : Color.black).opacity(isDark ? 0.16 : 0.09)
        VStack(spacing: 7) {
            Capsule().fill(gray).frame(width: 46, height: 17).frame(maxWidth: .infinity, alignment: .leading)
            Capsule().fill(gray).frame(width: 30, height: 17).frame(maxWidth: .infinity, alignment: .leading)
            Capsule().fill(color(theme.fill)).frame(width: 52, height: 17).frame(maxWidth: .infinity, alignment: .trailing)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Capsule().fill(gray).frame(height: 15)
                Circle().fill(color(theme.brand)).frame(width: 15, height: 15)
            }
        }
        .padding(11)
        .frame(height: 118)
        .background(color(theme.page), in: .rect(cornerRadius: 18))
    }

    private func color(_ hex: UInt32) -> Color { Color(uiColor: UIColor(hex: hex)) }
}

struct FontScreen: View {
    private let look = Look.shared
    private let fonts = Fonts.shared
    /// 受け取り終わったら使うもの。待つあいだに別のものを押したら、そちらを使う
    @State private var wanted: AppFont?
    @State private var isFailed = false

    var body: some View {
        Form {
            ForEach(AppFont.allCases) { font in
                Button { choose(font) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(font.title).font(sample(font, 18))
                            Text(AppFont.sample).font(sample(font, 15)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if fonts.loading.contains(font) {
                            ProgressView()
                        } else if look.font == font {
                            QIcon(name: "check", size: 22).foregroundStyle(Color.brand)
                        } else if !fonts.has(font) {
                            QIcon(name: "download", size: 22).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(font.title)
                .accessibilityAddTraits(look.font == font ? .isSelected : [])
            }
        }
        .formLook()
        .navigationTitle("フォント")
        .navigationBarTitleDisplayMode(.inline)
        .alert("ダウンロードできませんでした", isPresented: $isFailed) { Button("OK") {} }
    }

    private func choose(_ font: AppFont) {
        guard !fonts.has(font) else {
            wanted = nil
            return withAnimation { look.font = font }
        }
        wanted = font
        guard !fonts.loading.contains(font) else { return }
        Task {
            let isDone = await fonts.get(font)
            guard wanted == font else { return }
            wanted = nil
            if isDone { withAnimation { look.font = font } } else { isFailed = true }
        }
    }

    private func sample(_ font: AppFont, _ size: CGFloat) -> Font {
        font.sampleName.map { .custom($0, size: size) } ?? .system(size: size)
    }
}
