import CoreImage.CIFilterBuiltins
import PhotosUI
import SwiftUI

/// プロフィールの下書き。最初の画面と設定の両方で使う
@MainActor @Observable
final class ProfileDraft {
    var name: String
    var icon: String
    var tint: Tint
    private(set) var image: UIImage?
    private(set) var isLoading = false
    /// いま登録してある写真
    @ObservationIgnored private let photo: String?
    /// 新しく選んだ写真。変えていなければ nil、外したら空
    private var newPhoto: String?
    var selection: PhotosPickerItem? { didSet { load() } }

    init(_ person: Person? = nil) {
        name = person?.name ?? ""
        icon = person?.icon ?? "smile"
        tint = person?.color ?? .brand
        photo = person?.photo
        image = photo.flatMap { Faces.cached($0) }
    }

    /// 写真がまだ手元になければ、取ってくる。そのあいだに選び直したものは、そのまま残す
    func prepare() async {
        guard let photo, image == nil, newPhoto == nil else { return }
        let found = await Faces.load(photo)
        if image == nil, newPhoto == nil { image = found }
    }

    /// アイコンと色は、写真がないときだけ選べる
    var hasPhoto: Bool { image != nil || photo != nil && newPhoto == nil }

    var cleanName: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20)) }
    var profile: Store.Profile { .init(name: cleanName, icon: icon, tint: tint.rawValue, photo: newPhoto) }

    func removePhoto() {
        selection = nil
        image = nil
        newPhoto = ""
    }

    private func load() {
        guard let selection else { return }
        isLoading = true
        Task {
            if let raw = try? await selection.loadTransferable(type: Data.self), let data = await Faces.square(raw) {
                image = UIImage(data: data)
                newPhoto = data.base64EncodedString()
            }
            isLoading = false
        }
    }
}

/// 顔写真を選ぶ丸
struct FacePicker: View {
    @Bindable var draft: ProfileDraft

    var body: some View {
        // PhotosPicker の中身は別の場所で作られるので、見た目は先に組み立てて渡す
        let label = FaceLabel(image: draft.image, icon: draft.icon, tint: draft.tint, isLoading: draft.isLoading || draft.hasPhoto && draft.image == nil)
        PhotosPicker(selection: $draft.selection, matching: .images) { label }
            .buttonStyle(.plain)
            .accessibilityLabel("写真を選ぶ")
    }
}

private struct FaceLabel: View {
    let image: UIImage?
    let icon: String
    let tint: Tint
    let isLoading: Bool

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                QIcon(name: icon, style: .fill, size: 68).foregroundStyle(tint.color).opacity(isLoading ? 0 : 1)
            }
            if isLoading { ProgressView() }
        }
        .frame(width: 120, height: 120)
        .background(tint.color.opacity(0.2))
        .clipShape(.circle)
        .overlay(alignment: .bottomTrailing) {
            QIcon(name: "image", size: 19)
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.brandFill, in: .circle)
        }
    }
}

/// 紐付けの入口
struct StartScreen: View {
    /// 招待のリンクから開いたときのコード
    @Binding var code: String

    @State private var draft = ProfileDraft()
    @State private var isJoining = false
    @State private var isWorking = false
    @State private var message: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Text(verbatim: "Talku").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(Color.brand)
                FacePicker(draft: draft)
                TextField("あなたの名前", text: $draft.name)
                    .font(.ui(.title3))
                    .multilineTextAlignment(.center)
                    .textContentType(.nickname)
                    .submitLabel(.done)
                    .focused($isFocused)
                    .padding(.vertical, 14)
                    .background(Color.primary.opacity(0.06), in: .capsule)
                    .frame(maxWidth: 280)
                VStack(spacing: 10) {
                    if code.isEmpty {
                        MainButton(title: "相手を招待", icon: "user-plus") { work { try await Store.shared.create(draft.profile) } }
                        TextButton("招待コードを入力") { isJoining = true }
                    } else {
                        MainButton(title: "参加する", icon: "user-plus") { join(code) }
                        TextButton("自分から招待する") { code = "" }
                    }
                }
                .disabled(draft.cleanName.isEmpty || draft.isLoading || isWorking)
            }
            .padding(.top, 72)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.page)
        .tint(Color.brand)
        .overlay { if isWorking { ProgressView().controlSize(.large) } }
        .alert("招待コード", isPresented: $isJoining) {
            InviteField(join: join)
            Button("キャンセル", role: .cancel) {}
        }
        .alert(message ?? "", isPresented: $message.isPresent()) { Button("OK") {} }
    }

    private func join(_ text: String) {
        guard let invite = Store.inviteCode(from: text) else {
            message = "招待コードは12文字です。"
            return
        }
        work { try await Store.shared.join(invite, draft.profile) }
    }

    private func work(_ action: @escaping () async throws -> Void) {
        isFocused = false
        isWorking = true
        Task {
            do { try await action() } catch { message = error.localizedDescription }
            isWorking = false
        }
    }
}

private struct InviteField: View {
    let join: (String) -> Void
    @State private var text = ""

    var body: some View {
        TextField("ABCDEF-123456", text: $text).textInputAutocapitalization(.characters).autocorrectionDisabled()
        Button("参加する") { join(text) }
    }
}

/// QRコード、コード、リンクのどれでも招待できる
struct InviteSheet: View {
    private let store = Store.shared
    @Environment(\.dismiss) private var dismiss
    @State private var qr: UIImage?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Group {
                if let code = store.invite, let url = store.inviteURL { content(code, url) } else { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tint(Color.brand)
            .navigationTitle("招待")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseButton { dismiss() } }
        }
        .tint(Color.primary)
        .presentationDetents([.height(520), .large])
        .presentationBackground(Color.page)
        .task {
            guard store.invite == nil else { return }
            do { try await store.renewInvite() } catch { message = error.localizedDescription }
        }
        // 相手が入ると招待は無効になるので、閉じる
        .onChange(of: store.invite) { old, new in if old != nil, new == nil { dismiss() } }
        .alert(message ?? "", isPresented: $message.isPresent()) { Button("OK") { dismiss() } }
    }

    private func content(_ code: String, _ url: URL) -> some View {
        VStack(spacing: 22) {
            Group {
                if let qr { Image(uiImage: qr).interpolation(.none).resizable().scaledToFit() } else { Color.white }
            }
            .frame(width: 200, height: 200)
            .padding(16)
            .background(.white, in: .rect(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color(.separator), lineWidth: 0.5) }
            .accessibilityElement()
            .accessibilityLabel("招待のQRコード")

            Text(verbatim: "\(code.prefix(6))-\(code.suffix(6))")
                .font(.title2.monospaced().weight(.semibold))
                .textSelection(.enabled)
                .accessibilityIdentifier("invite-code")

            ShareLink(item: url) {
                HStack(spacing: 8) {
                    QIcon(name: "upload", size: 22)
                    Text("リンクを送る")
                }
                .font(.ui(.headline))
                .frame(width: 184, height: 38)
            }
            .buttonStyle(.glassProminent)
            .tint(Color.brandFill)
        }
        .task(id: url) { qr = Self.qr(url.absoluteString) }
    }

    private static func qr(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
