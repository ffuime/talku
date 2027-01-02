import PhotosUI
import SwiftUI

/// トークの文字、吹き出し、時刻
struct TalkLookScreen: View {
    @Bindable private var prefs = Prefs.shared

    private static let scales = [0.85, 1, 1.15, 1.3, 1.5]

    var body: some View {
        Form {
            Section { sample.listRowInsets(EdgeInsets()) }
            Section("文字の大きさ") {
                HStack(spacing: 14) {
                    Text("あ").font(.ui(size: 14))
                    Slider(value: Binding { Double(Self.scales.firstIndex(of: prefs.values.textScale) ?? 1) } set: { value in
                        let scale = Self.scales[min(Self.scales.count - 1, max(0, Int(value.rounded())))]
                        if scale != prefs.values.textScale {
                            Haptic.tick()
                            withAnimation(.snappy(duration: 0.2)) { prefs.values.textScale = scale }
                        }
                    }, in: 0...Double(Self.scales.count - 1), step: 1)
                    .accessibilityLabel("文字の大きさ")
                    Text("あ").font(.ui(size: 25))
                }
            }
            Section("自分の吹き出し") { BubbleTints(selection: $prefs.values.bubble, plain: .themeBubble) }
            Section("相手の吹き出し") { BubbleTints(selection: $prefs.values.partnerBubble, plain: Color(.systemGray4)) }
            Section("吹き出しの形") {
                HStack(spacing: 14) {
                    corner(3)
                    Slider(value: $prefs.values.corner, in: 2...22).accessibilityLabel("吹き出しの丸み")
                    corner(11)
                }
            }
            Section {
                Toggle(isOn: $prefs.values.showsTime) { RowLabel(title: "時刻", icon: "clock") }
                Toggle(isOn: $prefs.values.showsRead) { RowLabel(title: "既読", icon: "check-double") }
                Toggle(isOn: $prefs.values.showsLinks) { RowLabel(title: "リンクのプレビュー", icon: "link") }
            }
        }
        .formLook()
        .tint(Color.brand)
        .navigationTitle("トーク")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func corner(_ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.secondary, lineWidth: 2).frame(width: 26, height: 22)
    }

    /// いまの設定での見え方
    private var sample: some View {
        VStack(spacing: 10) {
            bubble("今日どこ行く？", isMine: false)
            bubble("駅前の喫茶店！", isMine: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background { BackdropView(id: Backdrop.chosen("")) }
    }

    private func bubble(_ text: String, isMine: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 5) {
            if isMine {
                Spacer(minLength: 0)
                meta(isMine: true)
            }
            Text(text)
                .font(.message)
                .foregroundStyle(isMine ? Color.bubbleText : Color.partnerBubbleText)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .padding(.bottom, BubbleShape.tail)
                .background { BubbleShape(isMine: isMine, hasTail: true, corner: prefs.values.corner).fill(isMine ? Color.bubble : Color.partnerBubble) }
            if !isMine {
                meta(isMine: false)
                Spacer(minLength: 0)
            }
        }
    }

    private func meta(isMine: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            if isMine, prefs.values.showsRead { Text("既読") }
            if prefs.values.showsTime { Text("12:34").monospacedDigit() }
        }
        .font(.ui(size: 11))
        .foregroundStyle(.secondary)
        .padding(.bottom, BubbleShape.tail + 2)
    }
}

/// 吹き出しの色。いちばん前は、テーマに合わせる色
private struct BubbleTints: View {
    @Binding var selection: Tint?
    let plain: Color

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                dot(plain, "テーマの色", isOn: selection == nil) { selection = nil }
                ForEach(Tint.allCases) { tint in dot(tint.color, tint.label, isOn: selection == tint) { selection = tint } }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
    }

    private func dot(_ color: Color, _ title: String, isOn: Bool, run: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { run() } } label: {
            Circle()
                .fill(color)
                .frame(width: 32, height: 32)
                .padding(5)
                .overlay { Circle().strokeBorder(color, lineWidth: isOn ? 2.5 : 0) }
                .frame(width: 46, height: 46)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: 背景

/// ルームの背景。room が nil なら、決めていないルームすべて
struct BackdropScreen: View {
    let room: Room?

    @State private var photo: PhotosPickerItem?
    @State private var isWorking = false

    private var key: String { room?.id ?? "" }
    private var chosen: String? { Prefs.now.backdrops[key] }

    var body: some View {
        ScrollView {
            if let chosen, chosen.hasPrefix(Backdrop.photo) { blur(chosen).padding(.horizontal, 16).padding(.top, 16) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
                if room != nil { tile("ほかと同じ", isOn: chosen == nil, id: Backdrop.chosen("")) { Backdrop.set(nil, for: key) } }
                tile("なし", isOn: chosen == "" || (room == nil && chosen == nil), id: "") { Backdrop.set("", for: key) }
                PhotosPicker(selection: $photo, matching: .images) {
                    let isOn = chosen?.hasPrefix(Backdrop.photo) == true
                    face("写真", isOn: isOn) {
                        ZStack {
                            if isOn, let chosen { BackdropView(id: chosen) } else { Color.primary.opacity(0.07) }
                            if isWorking { ProgressView() } else if !isOn { QIcon(name: "image", size: 30).foregroundStyle(.secondary) }
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("写真")
                ForEach(Backdrop.all) { item in tile(item.name, isOn: chosen == item.id, id: item.id) { Backdrop.set(item.id, for: key) } }
            }
            .padding(16)
        }
        .background(Color.group)
        .navigationTitle("背景")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photo) {
            guard let item = photo else { return }
            photo = nil
            isWorking = true
            Task {
                defer { isWorking = false }
                guard let data = try? await item.loadTransferable(type: Data.self), let id = await Backdrop.keep(data) else {
                    Store.shared.notice = "画像を読み込めませんでした。"
                    return
                }
                Backdrop.set(id, for: key)
            }
        }
    }

    /// 写真のぼかし具合
    private func blur(_ id: String) -> some View {
        HStack(spacing: 14) {
            QIcon(name: "image", size: 22).foregroundStyle(.secondary)
            Slider(value: Binding { Prefs.now.blurs[id] ?? 0 } set: { Prefs.shared.values.blurs[id] = $0 }, in: 0...1).tint(Color.brand).accessibilityLabel("ぼかし")
            QIcon(name: "image", size: 22).foregroundStyle(.secondary).blur(radius: 2.5)
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26))
        .transition(.opacity)
    }

    private func tile(_ title: String, isOn: Bool, id: String, pick: @escaping () -> Void) -> some View {
        Button(action: pick) { face(title, isOn: isOn) { BackdropView(id: id) } }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func face<Content: View>(_ title: String, isOn: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 7) {
            content()
                .frame(height: 150)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 6) {
                        Capsule().fill(Color.partnerBubble).frame(width: 46, height: 17).frame(maxWidth: .infinity, alignment: .leading)
                        Capsule().fill(Color.bubble).frame(width: 52, height: 17).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(11)
                }
                .clipShape(.rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(isOn ? Color.brand : Color.primary.opacity(0.12), lineWidth: isOn ? 3 : 1) }
            Text(title).font(.ui(.footnote, isOn ? .semibold : .regular))
        }
        .contentShape(.rect)
    }
}

/// トークの中から開く、そのルームの背景
struct BackdropSheet: View {
    let room: Room
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack { BackdropScreen(room: room).toolbar { CloseButton { dismiss() } } }
            .tint(Color.primary)
            .presentationDetents([.medium, .large])
    }
}

// MARK: お知らせ

/// 何を、いつ知らせるか。サーバーに置くので、送られてくる前に止まる
struct AlertsScreen: View {
    private static let sounds: [(name: String?, title: String)] = [
        (nil, "標準"), ("bell", "ベル"), ("glass", "グラス"), ("chime", "チャイム"), ("birdsong", "小鳥"), ("bloom", "つぼみ"), ("calypso", "カリプソ"),
        ("minuet", "メヌエット"), ("newmail", "メール"), ("spell", "魔法"), ("tiptoes", "しのび足"), ("update", "ポン"), ("silence", "鳴らさない"),
    ]

    @State private var alerts = Store.shared.me?.alerts ?? Alerts()

    var body: some View {
        Form {
            Section("届ける") {
                Toggle(isOn: $alerts.message) { RowLabel(title: "メッセージ", icon: "message-heart") }
                Toggle(isOn: $alerts.note) { RowLabel(title: "つぶやき", icon: "message-dots") }
                Toggle(isOn: $alerts.status) { RowLabel(title: "いまの状況", icon: "user-clock") }
                Toggle(isOn: $alerts.date) { RowLabel(title: "記念日", icon: "calendar-heart") }
            }
            Section("出し方") {
                Toggle(isOn: $alerts.body) { RowLabel(title: "中身を出す", icon: "eye") }
                Picker(selection: $alerts.sound) {
                    ForEach(Self.sounds, id: \.title) { Text($0.title).tag($0.name) }
                } label: { RowLabel(title: "音", icon: "bell-ring") }
            }
            Section("おやすみ時間") {
                Toggle(isOn: Binding { alerts.quiet != nil } set: { isOn in withAnimation { alerts.quiet = isOn ? Alerts.Quiet() : nil } }) {
                    RowLabel(title: "音を鳴らさない", icon: "moon")
                }
                if let quiet = alerts.quiet {
                    DatePicker("始まり", selection: time(quiet.from) { alerts.quiet?.from = $0 }, displayedComponents: .hourAndMinute)
                    DatePicker("終わり", selection: time(quiet.to) { alerts.quiet?.to = $0 }, displayedComponents: .hourAndMinute)
                }
            }
        }
        .formLook()
        .tint(Color.brand)
        .navigationTitle("お知らせ")
        .navigationBarTitleDisplayMode(.inline)
        // 続けて変えたときに、変えるたびに送らない
        .task(id: alerts) {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { save() }
        }
        .onDisappear(perform: save)
    }

    private func save() {
        var alerts = alerts
        // 始まりと終わりが同じなら、ないものとして扱う
        if let quiet = alerts.quiet, quiet.from == quiet.to { alerts.quiet = nil }
        guard alerts != (Store.shared.me?.alerts ?? Alerts()) else { return }
        Store.shared.setAlerts(alerts)
    }

    private func time(_ minutes: Int, _ set: @escaping (Int) -> Void) -> Binding<Date> {
        let calendar = Calendar.current
        return Binding {
            calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            set((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        }
    }
}

// MARK: リアクション

/// 長押しのメニューにすぐ出す、6つの絵文字
struct QuickEmojiScreen: View {
    @Bindable private var prefs = Prefs.shared
    @State private var editing: Slot?

    private struct Slot: Identifiable { let id: Int }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 0) {
                    ForEach(Array(prefs.values.quick.enumerated()), id: \.offset) { index, emoji in
                        Button { editing = Slot(id: index) } label: {
                            Text(emoji)
                                .font(.system(size: 31))
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .contentTransition(.opacity)
                                .background {
                                    if editing?.id == index {
                                        Circle().fill(Color.brand.opacity(0.16)).overlay { Circle().strokeBorder(Color.brand, lineWidth: 2.5) }
                                            .frame(width: 50, height: 50).transition(.scale(scale: 0.7).combined(with: .opacity))
                                    }
                                }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(index + 1)つ目 \(emoji)")
                    }
                }
            }
            .animation(.snappy(duration: 0.25), value: editing?.id)
            if prefs.values.quick != Prefs.Values().quick {
                Section { Button("はじめの6つに戻す") { withAnimation { prefs.values.quick = Prefs.Values().quick } } }
            }
        }
        .formLook()
        .tint(Color.brand)
        .navigationTitle("リアクション")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { slot in
            EmojiSheet(selected: prefs.values.quick[slot.id]) { emoji in
                guard let emoji else { return }
                withAnimation {
                    // もう並んでいるものを選んだら、場所を入れ替える
                    if let other = prefs.values.quick.firstIndex(of: emoji) { prefs.values.quick.swapAt(other, slot.id) } else { prefs.values.quick[slot.id] = emoji }
                }
            }
        }
    }
}

// MARK: 容量

struct StorageScreen: View {
    @State private var usage: Store.Usage?
    @State private var hasFailed = false
    @State private var cache: Int?
    @State private var isClearing = false

    var body: some View {
        Form {
            Section("サーバー") {
                if let usage {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(size(usage.files)).font(.ui(.title2, .bold))
                            Spacer()
                            Text(size(usage.limit)).font(.ui(.subheadline)).foregroundStyle(.secondary)
                        }
                        ProgressView(value: min(1, Double(usage.files) / Double(max(1, usage.limit))))
                    }
                    .padding(.vertical, 6)
                    LabeledContent { Text("\(usage.count)") } label: { RowLabel(title: "写真とファイル", icon: "images") }
                    LabeledContent { Text("\(usage.messages)") } label: { RowLabel(title: "メッセージ", icon: "message-heart") }
                } else if hasFailed {
                    Text("サーバーにつながりませんでした").foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            Section("このiPhone") {
                LabeledContent { Text(cache.map(size) ?? "") } label: { RowLabel(title: "キャッシュ", icon: "smartphone") }
                Button("キャッシュを消す") {
                    isClearing = true
                    Files.clearCache()
                    Task {
                        cache = await Files.cacheSize()
                        isClearing = false
                        Haptic.success()
                    }
                }
                .disabled(isClearing || cache == 0)
            }
        }
        .formLook()
        .tint(Color.brand)
        .navigationTitle("容量")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            cache = await Files.cacheSize()
            usage = await Store.shared.usage()
            hasFailed = usage == nil
        }
    }

    private func size(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .file)) }
}
