import CryptoKit
import LocalAuthentication
import SwiftUI

/// ロックを外すための、4桁か6桁のパスワード。このiPhoneのキーチェーンだけに置く
@MainActor @Observable
final class Passcode {
    static let shared = Passcode()

    private struct Saved: Codable { let salt: Data, hash: Data, count: Int }

    private(set) var count: Int?
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var isAsking = false
    /// 続けて間違えた回数と、次に試せる時刻
    fileprivate private(set) var misses = UserDefaults.standard.integer(forKey: "passcode.misses")
    fileprivate private(set) var waitsUntil = UserDefaults.standard.object(forKey: "passcode.until") as? Date

    var isSet: Bool { count != nil }

    private init() { count = Self.load()?.count }

    /// 入力してもらう。合っていれば true
    func ask() async -> Bool { await show(.ask) }

    /// 新しく決めてもらう
    func create() async -> Bool { await show(.create) }

    // MARK: 画面

    /// ロックの画面や、シートの上にも出せるように、別のウィンドウにする
    private func show(_ mode: PasscodeScreen.Mode) async -> Bool {
        guard !isAsking, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return false }
        isAsking = true
        defer { isAsking = false }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        return await withCheckedContinuation { answer in
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 2
            window.overrideUserInterfaceStyle = scene.windows.first?.overrideUserInterfaceStyle ?? .unspecified
            window.rootViewController = UIHostingController(rootView: PasscodeScreen(mode: mode) { [weak self] isPassed in
                guard let window = self?.window else { return }
                self?.window = nil
                UIView.animate(withDuration: 0.22) { window.alpha = 0 } completion: { _ in window.isHidden = true }
                answer.resume(returning: isPassed)
            })
            window.alpha = 0
            window.isHidden = false
            UIView.animate(withDuration: 0.22) { window.alpha = 1 }
            self.window = window
        }
    }

    // MARK: 確かめる

    private static let free = 5

    func matches(_ code: String) -> Bool {
        guard let saved = Self.load(), Self.hash(code, saved.salt) == saved.hash else {
            misses += 1
            // 5回を超えたら、間違えるたびに待ってもらう
            if misses >= Self.free { waitsUntil = Date().addingTimeInterval(min(900, 30 * pow(2, Double(misses - Self.free)))) }
            remember()
            return false
        }
        forgive()
        return true
    }

    func set(_ code: String) {
        let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        Self.store(Saved(salt: salt, hash: Self.hash(code, salt), count: code.count))
        count = Self.load()?.count
        forgive()
    }

    private func forgive() {
        misses = 0
        waitsUntil = nil
        remember()
    }

    private func remember() {
        UserDefaults.standard.set(misses, forKey: "passcode.misses")
        UserDefaults.standard.set(waitsUntil, forKey: "passcode.until")
    }

    /// 桁が少ないので、1回の計算をわざと重くする
    private static func hash(_ code: String, _ salt: Data) -> Data {
        var value = Data(SHA256.hash(data: salt + Data(code.utf8)))
        for _ in 0..<20_000 { value = Data(SHA256.hash(data: value + salt)) }
        return value
    }

    #if DEBUG
    /// 確認のたびに、決めていないところから始める
    func reset() {
        SecItemDelete(Self.query as CFDictionary)
        count = nil
        forgive()
    }
    #endif

    // MARK: キーチェーン

    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "talku.passcode", kSecAttrAccount: "passcode"]

    private static func load() -> Saved? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        return status == errSecSuccess ? (found as? Data).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } : nil
    }

    private static func store(_ saved: Saved) {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil)
    }
}

/// パスワードを入れる画面
struct PasscodeScreen: View {
    enum Mode { case ask, create }

    let done: (Bool) -> Void

    @State private var mode: Mode
    @State private var code = ""
    /// 決めるときの1回目
    @State private var first: String?
    @State private var length: Int
    @State private var shakes = 0
    @State private var now = Date()
    private let passcode = Passcode.shared

    init(mode: Mode, done: @escaping (Bool) -> Void) {
        self.done = done
        _mode = State(initialValue: mode)
        _length = State(initialValue: mode == .ask ? Passcode.shared.count ?? 4 : 4)
    }

    private var wait: Int { max(0, Int((passcode.waitsUntil?.timeIntervalSince(now) ?? 0).rounded(.up))) }

    private var title: String {
        if mode == .ask { return wait > 0 ? "あと\(wait)秒" : "パスワードを入力" }
        return first == nil ? "新しいパスワード" : "もう一度入力"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { done(false) } label: { QIcon(name: "close", size: 24).frame(width: 48, height: 48).contentShape(.circle) }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("閉じる")
                Spacer()
            }
            Spacer(minLength: 10)
            Text(title).font(.ui(.title3, .semibold)).contentTransition(.opacity)
            HStack(spacing: 20) {
                ForEach(0..<length, id: \.self) { index in
                    Circle().strokeBorder(Color.brand, lineWidth: 1.5)
                        .background { Circle().fill(index < code.count ? Color.brand : .clear) }
                        .frame(width: 15, height: 15)
                }
            }
            .padding(.top, 26)
            .modifier(Shake(amount: CGFloat(shakes)))
            .accessibilityElement()
            .accessibilityLabel("\(length)桁のうち\(code.count)桁")
            Group {
                if mode == .create, first == nil {
                    TextButton(length == 4 ? "6桁にする" : "4桁にする") {
                        withAnimation(.snappy(duration: 0.25)) {
                            code = ""
                            length = length == 4 ? 6 : 4
                        }
                    }
                } else if mode == .ask {
                    TextButton("忘れたとき") { forgot() }
                }
            }
            .frame(height: 44)
            .padding(.top, 14)
            Spacer(minLength: 10)
            pad.disabled(mode == .ask && wait > 0).opacity(mode == .ask && wait > 0 ? 0.35 : 1)
            Spacer(minLength: 10)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.page.ignoresSafeArea())
        .tint(Color.brand)
        .animation(.snappy(duration: 0.2), value: title)
        .task {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var pad: some View {
        Grid(horizontalSpacing: 26, verticalSpacing: 16) {
            ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                GridRow { ForEach(row, id: \.self) { key($0) } }
            }
            GridRow {
                Color.clear.frame(width: 78, height: 78)
                key(0)
                Button { if !code.isEmpty { code.removeLast() } } label: {
                    QIcon(name: "backspace", size: 28).frame(width: 78, height: 78).contentShape(.circle)
                }
                .buttonStyle(.plain)
                .opacity(code.isEmpty ? 0 : 1)
                .accessibilityLabel("1文字消す")
            }
        }
    }

    private func key(_ number: Int) -> some View {
        Button { press(number) } label: {
            Text("\(number)").font(.system(size: 34)).frame(width: 78, height: 78).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
    }

    private func press(_ number: Int) {
        guard code.count < length else { return }
        Haptic.tap(.light)
        code += "\(number)"
        guard code.count == length else { return }
        Task {
            // 最後の丸が埋まるのを見せてから、次へ進む
            try? await Task.sleep(for: .milliseconds(120))
            finish()
        }
    }

    private func finish() {
        let entered = code
        if mode == .ask {
            if passcode.matches(entered) { return done(true) }
            now = Date()
            miss()
        } else if let first {
            guard first == entered else {
                self.first = nil
                return miss()
            }
            passcode.set(entered)
            Haptic.success()
            done(true)
        } else {
            first = entered
            code = ""
        }
    }

    private func miss() {
        Haptic.tap(.heavy)
        code = ""
        withAnimation(.linear(duration: 0.4)) { shakes += 1 }
    }

    /// iPhoneのパスコードで本人だと分かれば、決め直せる
    private func forgot() {
        Task {
            guard await Guard.shared.passDevice("パスワードを決め直します") else { return }
            withAnimation(.snappy(duration: 0.25)) {
                mode = .create
                first = nil
                code = ""
            }
        }
    }
}

private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: sin(amount * .pi * 6) * 9, y: 0))
    }
}
