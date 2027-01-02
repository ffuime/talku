import OSLog
import SwiftData
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// タブの画面の上に、ルームを重ねる。タブバーは下の画面に残る。
/// SwiftUI の NavigationStack を外側に置くと、タブの中の NavigationStack とまとめられて落ちるので、外側だけ UIKit で作る。
/// 上のバーは画面ごとに自分で持つ。共有すると、動いているあいだルーム名が出ず、戻るボタンの場所もずれる
struct RoomStack: UIViewControllerRepresentable {
    @Binding var path: [String]
    let root: AnyView
    let room: (String) -> AnyView

    init(path: Binding<[String]>, @ViewBuilder root: () -> some View, @ViewBuilder room: @escaping (String) -> some View) {
        _path = path
        self.root = AnyView(root())
        self.room = { AnyView(room($0)) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: UIHostingController(rootView: Self.pass(root, context.environment)))
        if gateMode == 3 { navigation.navigationBar.isHidden = true } else { navigation.isNavigationBarHidden = true }
        navigation.view.addGestureRecognizer(Sniffer(target: nil, action: nil))
        navigation.delegate = context.coordinator
        context.coordinator.navigation = navigation
        navigation.loadViewIfNeeded()
        context.coordinator.allowPop([navigation.interactivePopGestureRecognizer, navigation.interactiveContentPopGestureRecognizer])
        return navigation
    }

    func updateUIViewController(_ navigation: UINavigationController, context: Context) {
        let keeper = context.coordinator, outer = context.environment
        keeper.stack = self
        keeper.outer = outer
        // ここで読んでおかないと、path が変わっても呼ばれない
        keeper.wanted = path
        (navigation.viewControllers.first as? UIHostingController<AnyView>)?.rootView = Self.pass(root, outer)
        for case let host as RoomHost in navigation.viewControllers { host.rootView = Self.pass(room(host.id), outer) }
        // 画面を作り直している途中では動かさない
        DispatchQueue.main.async { keeper.sync() }
    }

    /// 画面ごとに別の入れ物になるので、使う環境を渡しておく
    private static func pass(_ view: AnyView, _ outer: EnvironmentValues) -> AnyView {
        AnyView(view
            .environment(\.modelContext, outer.modelContext)
            .environment(\.scenePhase, outer.scenePhase)
            .environment(\.locale, outer.locale)
            .environment(\.font, outer.font)
            .environment(\.openURL, outer.openURL))
    }

    final class RoomHost: UIHostingController<AnyView> {
        let id: String

        init(id: String, view: AnyView) {
            self.id = id
            super.init(rootView: view)
        }

        override func accessibilityPerformEscape() -> Bool { navigationController?.popViewController(animated: true) != nil }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    }

    @MainActor final class Coordinator: NSObject, UINavigationControllerDelegate {
        var stack: RoomStack
        var outer = EnvironmentValues()
        weak var navigation: UINavigationController?
        /// 重ねたいルーム
        var wanted: [String] = []
        /// いま重なっているルーム
        private var shown: [String] = []
        private var gates: [PopGate] = []

        init(_ stack: RoomStack) { self.stack = stack }

        func allowPop(_ gestures: [UIGestureRecognizer?]) {
            if gateMode == 3 { return }
            gates = gestures.compactMap { $0 }.map { PopGate($0, navigation) }
        }

        /// path に合わせて重ね直す。動いている途中なら、終わってから
        func sync() {
            guard let navigation, wanted != shown else { return }
            if let moving = navigation.transitionCoordinator {
                moving.animate(alongsideTransition: nil) { _ in DispatchQueue.main.async { self.sync() } }
                return
            }
            let old = navigation.viewControllers.compactMap { $0 as? RoomHost }
            let hosts = wanted.enumerated().map { index, id in
                index < old.count && old[index].id == id ? old[index] : RoomHost(id: id, view: RoomStack.pass(stack.room(id), outer))
            }
            shown = wanted
            let isSeen = navigation.view.window != nil && UIApplication.shared.applicationState != .background
            navigation.setViewControllers([navigation.viewControllers[0]] + (hosts as [UIViewController]), animated: isSeen)
        }

        func navigationController(_ navigation: UINavigationController, didShow next: UIViewController, animated: Bool) {
            let now = navigation.viewControllers.compactMap { ($0 as? RoomHost)?.id }
            for (name, gesture) in [("edge", navigation.interactivePopGestureRecognizer), ("content", navigation.interactiveContentPopGestureRecognizer)] {
                swipeLog("didShow \(now) \(name) on=\(gesture?.isEnabled ?? false) delegate=\(gesture?.delegate.map { String(describing: type(of: $0)) } ?? "nil") \(gesture.map { String(describing: $0) } ?? "nil")")
            }
            if gateMode == 1 || gateMode == 2 { allowPop([navigation.interactivePopGestureRecognizer, navigation.interactiveContentPopGestureRecognizer]) }
            // 「戻る」や指で戻した分を伝える。そのあいだに行き先が変わっていたら、そちらに合わせる
            if now != shown {
                let isSame = wanted == shown
                shown = now
                if isSame {
                    wanted = now
                    stack.path = now
                }
            }
            sync()
        }
    }
}

/// 上のバーを隠していると、指で戻せなくなる。始めてよいかだけを自分で決め、あとは元のまま任せる
private final class PopGate: NSObject, UIGestureRecognizerDelegate {
    private weak var original: (any UIGestureRecognizerDelegate)?
    private weak var navigation: UINavigationController?

    init(_ gesture: UIGestureRecognizer, _ navigation: UINavigationController?) {
        original = gateMode == 0 ? gesture.delegate : nil
        swipeLog("gate \(type(of: gesture)) had \(gesture.delegate.map { String(describing: type(of: $0)) } ?? "nil")")
        self.navigation = navigation
        super.init()
        gesture.delegate = self
        gesture.addTarget(self, action: #selector(moved))
    }

    @objc private func moved(_ gesture: UIGestureRecognizer) { swipeLog("state \(type(of: gesture)) \(gesture.state.rawValue)") }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { gateMode == 2 }

    override func responds(to selector: Selector!) -> Bool { super.responds(to: selector) || original?.responds(to: selector) == true }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
    }

    /// 元のままだと、バーを隠しているあいだは指を受け取らない
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { (navigation?.viewControllers.count ?? 0) > 1 }
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool { (navigation?.viewControllers.count ?? 0) > 1 }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        let answer = mayBegin(gesture)
        swipeLog("shouldBegin \(type(of: gesture)) \(answer) speed=\(String(describing: (gesture as? UIPanGestureRecognizer)?.velocity(in: navigation?.view))) moving=\(navigation?.transitionCoordinator != nil)")
        return answer
    }

    private func mayBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let navigation, navigation.viewControllers.count > 1, navigation.transitionCoordinator == nil else { return false }
        if gesture is UIScreenEdgePanGestureRecognizer { return true }
        guard let pan = gesture as? UIPanGestureRecognizer else { return true }
        let speed = pan.velocity(in: navigation.view)
        guard speed.x > abs(speed.y) else { return false }
        // 横に動かせるものの上では、左端まで戻っているときだけ
        var view = navigation.view.hitTest(pan.location(in: navigation.view), with: nil)
        while let current = view {
            if let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1,
               scroll.contentOffset.x > 1 - scroll.adjustedContentInset.left { return false }
            view = current.superview
        }
        return true
    }
}

let gateMode = UserDefaults.standard.integer(forKey: "gate")
func swipeLog(_ line: String) { Logger(subsystem: "talku", category: "swipe").notice("\(gateMode) \(line, privacy: .public)") }

/// 指がどの操作に渡ったかを書き出すだけ
private final class Sniffer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private var seen: [UIGestureRecognizer] = []
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
        delegate = self
    }
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    private func list(_ step: String) {
        swipeLog(step)
        for one in seen where one !== self {
            swipeLog("  \(type(of: one)) state=\(one.state.rawValue) name=\(one.name ?? "-") in \(one.view.map { String(describing: type(of: $0)).prefix(50) } ?? "-")")
        }
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        seen = touch.gestureRecognizers ?? []
        list("began \(touch.location(in: nil)) on \(touch.view.map { String(describing: type(of: $0)).prefix(60) } ?? "-")")
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { list("ended \(touches.first?.location(in: nil) ?? .zero)"); state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { list("cancelled"); state = .failed }
}
