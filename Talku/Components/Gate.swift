import SwiftUI

/// アプリ全体のロック。シートの上にもかぶさるように、別のウィンドウで覆う
@MainActor @Observable
final class Gate {
    static let shared = Gate()

    /// 認証を待っているか。false なら、切り替え画面で中身を隠しているだけ
    fileprivate(set) var isLocked = true
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var isAsking = false
    @ObservationIgnored private var hasStarted = false

    private var isOn: Bool { Prefs.now.locksApp && Store.shared.isOn }

    /// アプリが前に出た
    func enter() {
        // 認証の画面が閉じたときにも呼ばれる
        guard !isAsking else { return }
        let isLate = leftAt.map { Date().timeIntervalSince($0) >= Double(Prefs.now.grace) } ?? !hasStarted
        hasStarted = true
        leftAt = nil
        guard isOn else { return open() }
        if isLate {
            isLocked = true
            show()
            ask()
        } else if !isLocked || window == nil { open() }
    }

    func leave() {
        guard isOn, !isAsking else { return }
        if !isLocked || leftAt == nil { leftAt = Date() }
        cover()
    }

    /// 切り替え画面に、中身を出さない
    func cover() {
        guard isOn, !isAsking, window == nil else { return }
        isLocked = false
        show()
    }

    func ask() {
        guard !isAsking else { return }
        isAsking = true
        Task {
            let isPassed = await Guard.shared.passApp()
            isAsking = false
            if isPassed { open() }
        }
    }

    private func open() {
        isLocked = false
        guard let window else { return }
        self.window = nil
        UIView.animate(withDuration: 0.2) { window.alpha = 0 } completion: { _ in window.isHidden = true }
    }

    private func show() {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: GateScreen())
        window.overrideUserInterfaceStyle = scene.windows.first?.overrideUserInterfaceStyle ?? .unspecified
        window.isHidden = false
        self.window = window
    }
}

private struct GateScreen: View {
    private let gate = Gate.shared

    var body: some View {
        ZStack {
            Color.page.ignoresSafeArea()
            VStack(spacing: 28) {
                QIcon(name: "lock-4", style: .fill, size: 52).foregroundStyle(Color.brand)
                if gate.isLocked { MainButton(title: "ロックを外す") { gate.ask() } }
            }
        }
        .tint(Color.primary)
    }
}
