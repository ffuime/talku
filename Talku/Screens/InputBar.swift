import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// トークの下の入力欄
struct InputBar: View {
    @Bindable var talk: Talk

    @FocusState private var isFocused: Bool
    @State private var isPickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var isShooting = false
    @State private var isPickingFile = false
    @State private var recorder = Recorder()
    /// スタンプの画面を、キーボードと同じ高さにするために覚えておく
    @AppStorage(StickerPanel.heightKey) private var keyboardHeight = 300.0

    private static let height: CGFloat = 50

    var body: some View {
        let isEmpty = talk.cleanText.isEmpty
        Group {
            if recorder.isOn {
                recording
            } else {
                GlassEffectContainer(spacing: 8) {
                    HStack(alignment: .bottom, spacing: 8) {
                        attachments(showsImage: isEmpty && !isFocused && !talk.isStamping)
                        field(isEmpty: isEmpty)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        // 下へ払うと、キーボードやスタンプの画面を閉じる
        .gesture(SwipeDown { putAway() })
        .animation(.snappy(duration: 0.22), value: isEmpty)
        .animation(.snappy(duration: 0.22), value: isFocused)
        .onChange(of: isFocused) {
            // ふつうはキーボードが出るときに入れ替える。外付けのキーボードだと出ないので、ここで閉じる
            guard isFocused, talk.isStamping else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                if isFocused, talk.isStamping { withAnimation(.snappy(duration: 0.25)) { talk.isStamping = false } }
            }
        }
        .onChange(of: talk.focus) { isFocused = true }
        // シートを閉じたあとに、キーボードが戻ってきて隠さないようにする
        .onChange(of: talk.sheet?.id) { if talk.sheet != nil { isFocused = false } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // キーボードの高さには、下の余白も入っている
            let bottom = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
            guard frame.height > 200 else { return }
            let height = frame.height - bottom
            if abs(keyboardHeight - height) > 1 { keyboardHeight = height }
            // キーボードと同じ速さで引っ込めると、入力欄の高さが動かない
            if talk.isStamping {
                let seconds = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
                withAnimation(.easeOut(duration: seconds)) { talk.isStamping = false }
            }
        }
        .photosPicker(isPresented: $isPickingPhotos, selection: $photos, maxSelectionCount: 20, selectionBehavior: .ordered, matching: .images)
        .onChange(of: photos) {
            let picked = photos
            guard !picked.isEmpty else { return }
            photos = []
            let group = picked.count > 1 ? UUID().uuidString : nil
            Task {
                for item in picked {
                    if let data = try? await item.loadTransferable(type: Data.self) { await talk.post(photo: data, group: group) }
                }
            }
        }
        .fullScreenCover(isPresented: $isShooting) {
            CameraPicker { image in
                isShooting = false
                guard let data = image?.jpegData(compressionQuality: 0.95) else { return }
                Task { await talk.post(photo: data) }
            }
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { talk.post(fileAt: url) }
        }
        .onDisappear { if recorder.isOn { recorder.cancel() } }
    }

    // MARK: 左の＋と写真

    private func attachments(showsImage: Bool) -> some View {
        HStack(spacing: 0) {
            Menu {
                Button { isPickingPhotos = true } label: { Label("写真", image: "q-image") }
                Button {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { isShooting = true } else { Store.shared.notice = "カメラを使えません。" }
                } label: { Label("カメラ", image: "q-camera") }
                Button { isPickingFile = true } label: { Label("ファイル", image: "q-file") }
                Button {
                    isFocused = false
                    talk.isStamping = false
                    Task { await recorder.begin() }
                } label: { Label("ボイスメッセージ", image: "q-mic") }
                Button { talk.sheet = .place } label: { Label("場所", image: "q-map-pin") }
            } label: {
                QIcon(name: "plus", size: 25).frame(width: showsImage ? 44 : Self.height, height: Self.height).contentShape(.rect)
            }
            .menuOrder(.fixed)
            .accessibilityLabel("追加")
            if showsImage {
                Button { isPickingPhotos = true } label: {
                    QIcon(name: "image", size: 24).frame(width: 44, height: Self.height).contentShape(.rect)
                }
                .accessibilityLabel("写真")
                .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.primary)
        .padding(.horizontal, showsImage ? 4 : 0)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    // MARK: 入力欄

    private func field(isEmpty: Bool) -> some View {
        VStack(spacing: 0) {
            if let mode = talk.mode {
                modeBar(mode).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            line(isEmpty: isEmpty)
        }
        .clipShape(.rect(cornerRadius: Self.height / 2))
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Self.height / 2))
        .tint(Color.brand)
    }

    private func line(isEmpty: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 2) {
            TextField("メッセージ", text: $talk.text, axis: .vertical)
                .font(.ui(.body))
                .lineLimit(1...7)
                .focused($isFocused)
                .padding(.leading, 18)
                // 日本語を入れると1行が少し高くなる。それでも枠の高さが変わらないように、余白は小さめにしておく
                .padding(.vertical, 10)
                .frame(minHeight: Self.height)
                .accessibilityIdentifier("message-text")
            if isEmpty, talk.mode?.isEditing != true {
                Button(action: toggleStickers) {
                    QIcon(name: talk.isStamping ? "keyboard" : "cat", size: 25).frame(width: 46, height: Self.height).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(talk.isStamping ? "キーボード" : "スタンプ")
                .padding(.trailing, 3)
                .transition(.scale.combined(with: .opacity))
            } else if !isEmpty {
                sendButton.padding(5).transition(.scale.combined(with: .opacity))
            }
        }
    }

    private func putAway() {
        if isFocused { isFocused = false }
        if talk.isStamping { withAnimation(.snappy(duration: 0.25)) { talk.isStamping = false } }
    }

    private func toggleStickers() {
        if talk.isStamping {
            isFocused = true
        } else {
            isFocused = false
            withAnimation(.snappy(duration: 0.25)) { talk.isStamping = true }
        }
    }

    /// 押すと送る。長押しで送り方を選ぶ
    @ViewBuilder private var sendButton: some View {
        if talk.mode?.isEditing == true {
            Button { talk.send() } label: { sendLabel("check") }.buttonStyle(.plain).accessibilityLabel("保存")
        } else {
            Menu {
                Button { talk.sheet = .schedule(nil) } label: { Label("送信予約", image: "q-calendar-clock") }
                Button { talk.send(.init(isSilent: true)) } label: { Label("ミュートで送信", image: "q-bell-off") }
                // ロックしたルームでは、いつも内容を隠す
                if !talk.room.isLocked {
                    Button { talk.send(.init(isHidden: true)) } label: { Label("内容を隠して送信", image: "q-eye-off") }
                }
            } label: {
                sendLabel("send")
            } primaryAction: {
                talk.send()
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .tint(Color.primary)
            .accessibilityLabel("送信")
        }
    }

    private func sendLabel(_ icon: String) -> some View {
        QIcon(name: icon, style: icon == "send" ? .fill : .outline, size: 21)
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(Color.brandFill, in: .circle)
            .contentShape(.circle)
    }

    // MARK: 返信・編集中

    /// 入力欄の枠の中に、上からくっつける
    private func modeBar(_ mode: Talk.Mode) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { talk.jump = mode.line.id } label: {
                    HStack(spacing: 10) {
                        if mode.isEditing {
                            QIcon(name: "pencil", size: 17).foregroundStyle(Color.brand).frame(width: 30, height: 30).background(Color.brand.opacity(0.14), in: .circle)
                        } else {
                            Face(person: Store.shared.people[mode.line.authorID], size: 30)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(mode.isEditing ? "編集" : "\(Store.shared.people[mode.line.authorID]?.name ?? "")へ返信").font(.ui(.subheadline, .semibold))
                            Text(mode.line.summary).font(.ui(.footnote)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if mode.line.kind == .image, let key = mode.line.data.key {
                            FileImage(key: key, maxPixel: 900).scaledToFill().frame(width: 34, height: 34).clipShape(.rect(cornerRadius: 8))
                        }
                    }
                    .contentShape(.rect)
                }
                .accessibilityIdentifier("mode")
                Button { talk.cancelMode() } label: {
                    QIcon(name: "close", size: 19).foregroundStyle(.secondary).frame(width: 40, height: 44).contentShape(.rect)
                }
                .accessibilityLabel(mode.isEditing ? "編集をやめる" : "返信をやめる")
            }
            .buttonStyle(.plain)
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 52)
            Divider().padding(.horizontal, 14)
        }
    }

    // MARK: 録音

    private var recording: some View {
        HStack(spacing: 14) {
            Button { recorder.cancel() } label: { QIcon(name: "trash", size: 24).foregroundStyle(.red).frame(width: 50, height: 50).contentShape(.rect) }
                .accessibilityLabel("録音をやめる")
            Circle().fill(.red).frame(width: 10, height: 10)
            TimelineView(.periodic(from: .now, by: 0.5)) { time in
                Text(VoiceView.time(max(0, time.date.timeIntervalSince(recorder.startedAt ?? time.date)))).font(.ui(.title3).monospacedDigit())
            }
            Spacer()
            Button {
                if let voice = recorder.finish() {
                    talk.post(.voice, data: MessageData(key: UUID().uuidString, seconds: voice.seconds), file: voice.data)
                }
            } label: { sendLabel("send") }
            .accessibilityLabel("送信")
            .padding(5)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .transition(.opacity)
    }
}

/// 下へ払う動き。入力欄の上から払うと SwiftUI の DragGesture には届かないので、UIKitで受け取る
private struct SwipeDown: UIGestureRecognizerRepresentable {
    let action: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let speed = pan.velocity(in: view)
            guard speed.y > 0, speed.y > abs(speed.x) * 1.3 else { return false }
            // 長い文を上へ戻しているあいだは閉じない
            var touched = view.hitTest(pan.location(in: view), with: nil)
            while let current = touched {
                if let text = current as? UITextView, text.contentOffset.y > 1 { return false }
                touched = current.superview
            }
            return true
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) { if pan.state == .began { action() } }
}

/// キーボードの代わりに出る、スタンプの一覧
struct StickerPanel: View {
    static let heightKey = "keyboard.height"

    let talk: Talk

    private let store = Store.shared
    @State private var isAdding = false
    @State private var photo: PhotosPickerItem?
    @State private var deleting: StickerItem?
    /// 背景を抜いている途中
    @State private var isWorking = false

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                Button { isAdding = true } label: {
                    QIcon(name: "plus", size: 28)
                        .foregroundStyle(.secondary)
                        .opacity(isWorking ? 0 : 1)
                        .overlay { if isWorking { ProgressView() } }
                        .frame(maxWidth: .infinity, minHeight: 78)
                        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 18))
                }
                .disabled(isWorking)
                .accessibilityLabel("スタンプを追加")
                ForEach(store.stickers) { item in
                    Button { send(item) } label: {
                        StickerView(key: item.key).frame(maxWidth: .infinity).frame(height: 78).contentShape(.rect)
                    }
                    .contextMenu {
                        Button(role: .destructive) { deleting = item } label: { Label("削除", image: "q-trash") }.tint(.red)
                    }
                    .accessibilityLabel("スタンプ")
                }
                ForEach(IconCatalog.stickers, id: \.icon) { item in
                    Button { talk.post(.sticker, data: MessageData(icon: item.icon, tint: item.tint.rawValue)) } label: {
                        QIcon(name: item.icon, style: .duotone, size: 54)
                            .foregroundStyle(item.tint.color)
                            .frame(maxWidth: .infinity, minHeight: 78)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel(IconCatalog.names[item.icon] ?? item.icon)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .scrollEdgeEffectHidden(true, for: .all)
        .clipped()
        .photosPicker(isPresented: $isAdding, selection: $photo, matching: .images)
        .onChange(of: photo) {
            guard let item = photo else { return }
            photo = nil
            isWorking = true
            Task {
                defer { isWorking = false }
                guard let data = try? await item.loadTransferable(type: Data.self), let art = await Files.sticker(data) else {
                    store.notice = "画像を読み込めませんでした。"
                    return
                }
                store.addSticker(art)
            }
        }
        .alert("スタンプを削除しますか？", isPresented: $deleting.isPresent(), presenting: deleting) { item in
            Button("削除", role: .destructive) { store.deleteSticker(item) }
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text("2人ともの一覧から消えます。")
        }
    }

    private func send(_ item: StickerItem) {
        Task {
            guard let image = await Files.image(item.key, maxPixel: 512) else { return }
            talk.post(.sticker, data: MessageData(key: item.key, width: image.size.width, height: image.size.height))
        }
    }
}

/// 送信予約の時刻を選ぶ
struct ScheduleSheet: View {
    let talk: Talk
    /// すでにある送信予約。nil なら、入力している文字を予約する
    let line: Line?

    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(talk: Talk, line: Line?) {
        self.talk = talk
        self.line = line
        // 初めは、1時間後のきりのよい時刻
        let hour = Calendar.current.dateInterval(of: .hour, for: Date().addingTimeInterval(2 * 3600))?.start ?? Date().addingTimeInterval(3600)
        _date = State(initialValue: line?.sentAt ?? hour)
    }

    var body: some View {
        NavigationStack {
            DatePicker("送る時刻", selection: $date, in: Date()...Date().addingTimeInterval(365 * 24 * 3600))
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(Color.brand)
                .padding(.horizontal, 16)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle("送信予約")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    CloseButton { dismiss() }
                    ToolbarItem(placement: .topBarTrailing) { ConfirmButton(title: "予約", action: save) }
                }
        }
        .tint(Color.primary)
        .presentationDetents([.height(520), .large])
        .presentationBackground(Color.page)
    }

    private func save() {
        if let line {
            if let message = Store.shared.message(line.id) { Store.shared.reschedule(message, to: date) }
        } else {
            talk.send(.init(due: date))
        }
        dismiss()
    }
}
