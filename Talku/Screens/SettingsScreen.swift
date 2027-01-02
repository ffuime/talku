import SwiftData
import SwiftUI

struct SettingsScreen: View {
    private let store = Store.shared
    private let look = Look.shared
    @Bindable private var prefs = Prefs.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Query(filter: #Predicate<Room> { $0.isHidden }) private var hidden: [Room]
    @State private var isInviting = false
    @State private var isRenewing = false
    @State private var isCancelling = false
    @State private var isLeaving = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("アカウント") {
                    NavigationLink { ProfileScreen() } label: {
                        HStack(spacing: 12) {
                            Face(person: store.me, size: 44)
                            Text(store.me?.name ?? "").font(.ui(.headline))
                        }
                    }
                }

                Section("相手") {
                    if let partner = store.partner {
                        HStack(spacing: 12) {
                            Face(person: partner, size: 44)
                            Text(partner.name).font(.ui(.headline))
                        }
                        if partner.gone == true {
                            Button { isInviting = true } label: { RowLabel(title: "招待する", icon: "user-plus") }
                        } else {
                            Button { isRenewing = true } label: { RowLabel(title: "招待し直す", icon: "refresh") }
                        }
                        Button(role: .destructive) { isLeaving = true } label: {
                            Label { Text("紐付けを解除") } icon: { QIcon(name: "logout", size: 22) }.foregroundStyle(.red)
                        }
                    } else {
                        Button { isInviting = true } label: { RowLabel(title: "招待する", icon: "user-plus") }
                        Button(role: .destructive) { isCancelling = true } label: { Text("招待をやめる").foregroundStyle(.red) }
                    }
                }

                Section("見た目") {
                    NavigationLink { ThemeScreen() } label: {
                        LabeledContent { Text(scheme == .dark ? look.dark.name : look.light.name) } label: { RowLabel(title: "テーマ", icon: "palette") }
                    }
                    NavigationLink { FontScreen() } label: {
                        LabeledContent { Text(look.font.title) } label: { RowLabel(title: "フォント", icon: "text") }
                    }
                    NavigationLink { TalkLookScreen() } label: { RowLabel(title: "トーク", icon: "message-dots") }
                    NavigationLink { BackdropScreen(room: nil) } label: { RowLabel(title: "背景", icon: "image") }
                }

                Section("通知") {
                    NavigationLink { BarkScreen() } label: {
                        LabeledContent { Text(store.me?.notifies == true ? "登録済み" : "未登録") } label: { RowLabel(title: "Bark", icon: "bell") }
                    }
                    NavigationLink { AlertsScreen() } label: { RowLabel(title: "お知らせ", icon: "sliders") }
                    NavigationLink { ScreenTimeScreen() } label: { RowLabel(title: "スクリーンタイム", icon: "hourglass") }
                }

                Section("操作") {
                    NavigationLink { QuickEmojiScreen() } label: {
                        LabeledContent { Text(Prefs.now.quick.joined()) } label: { RowLabel(title: "リアクション", icon: "smile") }
                    }
                    Picker(selection: $prefs.values.doubleTap) {
                        ForEach(Prefs.DoubleTap.allCases) { Text($0.title).tag($0) }
                    } label: { RowLabel(title: "ダブルタップ", icon: "click") }
                    Toggle(isOn: $prefs.values.returnSends) { RowLabel(title: "改行キーで送信", icon: "corner-down-left") }
                    Toggle(isOn: $prefs.values.vibrates) { RowLabel(title: "振動", icon: "smartphone") }
                }

                Section("データと安全") {
                    NavigationLink { StorageScreen() } label: { RowLabel(title: "容量", icon: "hard-drive") }
                    Picker(selection: $prefs.values.quality) {
                        ForEach(Prefs.Quality.allCases) { Text($0.title).tag($0) }
                    } label: { RowLabel(title: "写真の画質", icon: "images") }
                    Toggle(isOn: Binding { prefs.values.locksApp } set: { setLock($0) }) { RowLabel(title: "アプリをロック", icon: "lock-4") }
                    if prefs.values.locksApp {
                        Picker(selection: $prefs.values.grace) {
                            Text("すぐ").tag(0)
                            Text("1分後").tag(60)
                            Text("5分後").tag(300)
                            Text("1時間後").tag(3600)
                        } label: { RowLabel(title: "ロックするまで", icon: "hourglass") }
                    }
                    Button(action: changePasscode) {
                        LabeledContent { Text(Passcode.shared.isSet ? "設定済み" : "なし") } label: { RowLabel(title: "パスワード", icon: "password") }
                    }
                }

                Section("トークルーム") {
                    NavigationLink { HiddenRoomsScreen() } label: {
                        LabeledContent { Text("\(hidden.count)") } label: { RowLabel(title: "非表示のルーム", icon: "eye-off") }
                    }
                }

                Section("このアプリ") {
                    NavigationLink { AboutScreen() } label: { RowLabel(title: "アプリ情報", icon: "info") }
                    NavigationLink { PaperScreen(paper: .terms) } label: { RowLabel(title: "利用規約", icon: "file-text") }
                    NavigationLink { PaperScreen(paper: .privacy) } label: { RowLabel(title: "プライバシーポリシー", icon: "shield-check") }
                    if let problem = store.problem { Text(problem).font(.ui(.footnote)).foregroundStyle(.red) }
                }
            }
            .animation(.default, value: prefs.values.locksApp)
            .formLook()
            .tint(Color.brand)
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseButton { dismiss() } }
        }
        .tint(Color.primary)
        .sheet(isPresented: $isInviting) { InviteSheet() }
        .alert("相手を招待し直しますか？", isPresented: $isRenewing) {
            Button("招待する") { isInviting = true }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("相手が機種変更などで入れなくなったときに使います。新しい招待で入ると、前のiPhoneでは使えなくなります。")
        }
        .alert("招待をやめますか？", isPresented: $isCancelling) {
            Button("やめる", role: .destructive) {
                Task {
                    do {
                        try await store.cancelInvite()
                        dismiss()
                    } catch { message = error.localizedDescription }
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("今あるトークは消え、元に戻せません。")
        }
        .alert("紐付けを解除しますか？", isPresented: $isLeaving) {
            Button("解除", role: .destructive) {
                Task {
                    do {
                        try await store.leave()
                        dismiss()
                    } catch { message = error.localizedDescription }
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text(store.partner?.gone == true ? "相手はもう解除しています。トークは全部消え、元に戻せません。"
                 : "このiPhoneからトークが全部消えます。相手には残り、相手に招待してもらうと元に戻れます。")
        }
        .alert(message ?? "", isPresented: $message.isPresent()) { Button("OK") {} }
    }

    /// 掛けるときはパスワードを決めてもらい、外すときは本人かを確かめる
    private func setLock(_ isOn: Bool) {
        Task {
            if isOn, await !Guard.shared.prepare() { return }
            if !isOn, await !Guard.shared.pass("アプリのロックを外します") { return }
            prefs.values.locksApp = isOn
        }
    }

    private func changePasscode() {
        Task {
            if Passcode.shared.isSet, await !Guard.shared.pass("パスワードを変えます") { return }
            _ = await Passcode.shared.create()
        }
    }

}

struct ProfileScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ProfileDraft(Store.shared.me)

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    FacePicker(draft: draft)
                    if draft.hasPhoto { TextButton("写真を外す") { draft.removePhoto() } }
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            Section("名前") { TextField("名前", text: $draft.name) }
            if !draft.hasPhoto {
                Section("アイコン") { IconGrid(icons: IconCatalog.avatar, style: .fill, tint: draft.tint, selection: $draft.icon) }
                Section("カラー") { TintGrid(selection: $draft.tint) }
            }
        }
        .formLook()
        .tint(Color.brand)
        .task { await draft.prepare() }
        .navigationTitle("アカウント")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ConfirmButton(title: "保存") {
                    Store.shared.setProfile(draft.profile)
                    dismiss()
                }
                .disabled(draft.cleanName.isEmpty || draft.isLoading)
            }
        }
    }
}

/// 通知を届けるBarkの登録
struct BarkScreen: View {
    private let store = Store.shared
    @State private var text = ""
    @State private var isWorking = false
    @State private var message: String?

    private var key: String? { Self.key(from: text) }

    /// Barkの「コピー」で入る curl の文でも、URLでも、キーだけでもよい。途中で折り返していてもよい
    nonisolated static func key(from text: String) -> String? {
        let text = text.filter { !$0.isWhitespace }
        if let found = text.firstMatch(of: #/api\.day\.app/?([A-Za-z0-9]{10,64}?)(?=https?:|[^A-Za-z0-9]|$)/#) { return String(found.1) }
        if let found = text.firstMatch(of: #/device_key"?[:=]"?([A-Za-z0-9]{10,64})/#) { return String(found.1) }
        return text.wholeMatch(of: #/[A-Za-z0-9]{10,64}/#).map { String($0.output) }
    }

    var body: some View {
        Form {
            if let url = URL(string: "https://apps.apple.com/app/id1403753865") {
                Section {
                    Link(destination: url) { RowLabel(title: "Barkを入れる", icon: "external-link") }
                }
            }
            Section("Barkのキー") {
                TextField("https://api.day.app/…", text: $text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    guard let key else { return message = "キーが見つかりません" }
                    work("登録しました") { try await store.setBark(key) }
                } label: {
                    HStack {
                        Text("登録して、試しに送る")
                        Spacer()
                        if isWorking { ProgressView() }
                    }
                }
                .disabled(text.isEmpty || isWorking)
            }
            if store.me?.notifies == true {
                Section {
                    Button(role: .destructive) { work("登録を外しました") { try await store.setBark(nil) } } label: { Text("登録を外す").foregroundStyle(.red) }
                        .disabled(isWorking)
                }
            }
        }
        .formLook()
        .tint(Color.brand)
        .navigationTitle("Bark")
        .navigationBarTitleDisplayMode(.inline)
        .alert(message ?? "", isPresented: $message.isPresent()) { Button("OK") {} }
    }

    private func work(_ done: String, _ action: @escaping () async throws -> Void) {
        isWorking = true
        Task {
            do {
                try await action()
                text = ""
                message = done
            } catch { message = error.localizedDescription }
            isWorking = false
        }
    }
}

/// 休止時間や使用時間の制限で止まらないようにする手順
struct ScreenTimeScreen: View {
    private let steps = ["「設定」を開く", "「スクリーンタイム」を開く", "「常に許可」を開く", "「Talku」と「Bark」の＋を押す"]

    var body: some View {
        Form {
            Section {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(spacing: 14) {
                        Text("\(index + 1)")
                            .font(.ui(.subheadline, .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.brandFill, in: .circle)
                        Text(step)
                    }
                }
            } footer: {
                Text("スクリーンタイムのパスコードがあるときは、設定した人に入れてもらってください。")
            }
        }
        .formLook()
        .navigationTitle("スクリーンタイム")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HiddenRoomsScreen: View {
    @Query(filter: #Predicate<Room> { $0.isHidden }, sort: \Room.updatedAt, order: .reverse) private var rooms: [Room]

    var body: some View {
        List(rooms) { room in
            HStack(spacing: 12) {
                RoomIcon(icon: room.icon, tint: room.tint, size: 40)
                Text(room.name).font(.ui(.headline)).lineLimit(1)
                Spacer()
                TextButton("表示する") { withAnimation { Store.shared.setHidden([room], false) } }
            }
        }
        .overlay { if rooms.isEmpty { ContentUnavailableView { Text("非表示のルームはありません") } } }
        .formLook()
        .tint(Color.brand)
        .navigationTitle("非表示のルーム")
        .navigationBarTitleDisplayMode(.inline)
    }
}
