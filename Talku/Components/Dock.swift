import SwiftUI

/// トークの下の部分の高さ。キーボードやスタンプの画面が出た分だけ、吹き出しと入力欄をそのまま持ち上げる。
/// 余白を変えると、iOSがスクロールの位置を直そうとして跳ねるので、余白は変えない
@MainActor @Observable
final class Dock {
    /// 1行のときの、入力欄の高さ
    static let base: CGFloat = 66
    private static let heightKey = "keyboard.height"
    /// キーボードと同じ動き
    static let motion = Animation.interpolatingSpring(mass: 3, stiffness: 1000, damping: 109.5)

    /// 下の余白から上に出ている、キーボードの高さ
    private(set) var keyboard: CGFloat = 0
    /// スタンプの画面の、見えている高さ
    private(set) var panel: CGFloat = 0
    private(set) var showsPanel = false
    /// スタンプの画面を、キーボードと同じ高さにするために覚えておく
    private(set) var panelHeight: CGFloat
    /// いまの入力欄の高さ
    var bar: CGFloat = Dock.base

    @ObservationIgnored weak var scroll: UIScrollView?
    /// 開いた直後だけ true。画面の余白や行の高さが決まりきるまで、いちばん下に合わせ続ける
    @ObservationIgnored var isSettling = true
    /// 入力欄の後ろに敷いたもの。ここから入力欄を探す
    @ObservationIgnored fileprivate weak var pad: UIView?
    @ObservationIgnored private var typing: Task<Void, Never>?
    @ObservationIgnored private var glider: Glider?

    var lift: CGFloat { max(keyboard, panel) }

    init() {
        let saved = UserDefaults.standard.double(forKey: Self.heightKey)
        panelHeight = saved > 200 ? saved : 300
    }

    // MARK: キーボード

    fileprivate func setKeyboard(_ height: CGFloat, _ spring: CASpringAnimation?) {
        guard abs(height - keyboard) > 0.25 else { return }
        if let spring {
            if height > 200, abs(panelHeight - height) > 1 {
                if panel == 0 { panelHeight = height }
                UserDefaults.standard.set(Double(height), forKey: Self.heightKey)
            }
            let old = keyboard, rise = max(height, panel) - lift
            if !Ride.along(spring, rise: rise, in: pad?.owner?.view, scroll: scroll, move: { withoutAnimation { keyboard = height } }) {
                withoutAnimation { keyboard = old }
                // iOSの動きは、これより重くはならない
                let damping = min(spring.damping, 2 * sqrt(spring.mass * spring.stiffness))
                withAnimation(.interpolatingSpring(mass: spring.mass, stiffness: spring.stiffness, damping: damping)) { keyboard = height }
            }
            guard height > 0, panel > 0 else { return }
            // スタンプの画面は、キーボードの後ろに隠れてから片付ける
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                guard keyboard > 0 else { return }
                withAnimation(Self.motion) { panel = 0 }
                showsPanel = false
                if keyboard > 200 { panelHeight = keyboard }
            }
        } else {
            let old = lift
            withoutAnimation { keyboard = height }
            follow(old - lift)
        }
    }

    /// 吹き出しの上から指で引き下げているあいだは、下がった分だけ送り直す。指の2倍動いてしまわないようにする
    private func follow(_ fall: CGFloat) {
        guard let scroll, scroll.isTracking, fall != 0 else { return }
        let end = scroll.end
        let y = min(end, scroll.contentOffset.y + fall)
        if scroll.contentOffset.y < end || fall < 0 { scroll.contentOffset.y = y }
    }

    /// 入力欄を選んで、キーボードを出す。メニューや写真を閉じている途中だと選べないので、選べるまで少し待つ
    func type() {
        typing?.cancel()
        typing = Task {
            for wait in [30, 60, 120, 200, 300, 400] {
                try? await Task.sleep(for: .milliseconds(wait))
                if Task.isCancelled || focusField() { return }
            }
        }
    }

    private func focusField() -> Bool {
        func find(_ view: UIView) -> UIView? {
            if view is UITextView || view is UITextField { return view }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        guard let screen = pad?.owner?.view, let field = find(screen) else { return false }
        return field.isFirstResponder || field.becomeFirstResponder()
    }

    /// なめらかに、いちばん下へ
    func glide() {
        guard let scroll else { return }
        glider?.stop()
        glider = Glider(scroll)
    }

    func stopGliding() { glider?.stop() }

    /// 動きを付けずに、いちばん下へ
    fileprivate func settle() {
        guard isSettling, let scroll else { return }
        if scroll.isTracking || scroll.isDragging {
            isSettling = false
            return
        }
        let end = scroll.end
        if abs(scroll.contentOffset.y - end) > 0.5 { scroll.contentOffset.y = end }
    }

    // MARK: スタンプの画面

    func openPanel() {
        typing?.cancel()
        // 先に後ろへ出しておくと、キーボードが引っ込むだけで見えてくる
        let isBehind = keyboard > 1
        withoutAnimation {
            showsPanel = true
            if isBehind { panel = panelHeight }
        }
        if !isBehind { Task { withAnimation(Self.motion) { panel = panelHeight } } }
    }

    func closePanel() {
        withAnimation(Self.motion) { panel = 0 } completion: { [self] in if panel == 0 { showsPanel = false } }
    }

    /// 指で下げているあいだ
    fileprivate func pullPanel(_ distance: CGFloat) { withoutAnimation { panel = max(0, panelHeight - max(0, distance)) } }

    fileprivate func settlePanel() { withAnimation(Self.motion) { panel = panelHeight } }
}

/// 送ったばかりの行は、広がりながら出てくる。行き先を先に決めると手前で止まるので、動いていく下の端を最後まで追う
@MainActor private final class Glider: NSObject {
    private weak var scroll: UIScrollView?
    private var clock: CADisplayLink?
    private let start = CACurrentMediaTime()

    init(_ scroll: UIScrollView) {
        self.scroll = scroll
        super.init()
        let clock = CADisplayLink(target: self, selector: #selector(tick))
        clock.add(to: .main, forMode: .common)
        self.clock = clock
    }

    func stop() {
        clock?.invalidate()
        clock = nil
    }

    @objc private func tick(_ clock: CADisplayLink) {
        // 指で触ったら、そこでやめる
        guard let scroll, scroll.window != nil, !scroll.isTracking, !scroll.isDragging else { return stop() }
        let left = scroll.end - scroll.contentOffset.y, time = CACurrentMediaTime() - start
        if abs(left) > 0.5 {
            let step = min(0.05, max(0, clock.targetTimestamp - clock.timestamp))
            // はじめはゆっくり動き出す
            scroll.contentOffset.y += left * (1 - exp(-step * 15 * min(1, 0.3 + time * 7)))
        } else if left != 0 {
            scroll.contentOffset.y = scroll.end
        }
        // 吹き出しの高さが決まるのが遅れても、いちばん下に着くまで続ける
        if time > 1.2, abs(left) <= 0.5 || time > 2.5 { stop() }
    }
}

private extension UIScrollView {
    /// いちばん下まで送ったときの位置
    var end: CGFloat { max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height) }
}

/// キーボードと同じ動きで、吹き出しと入力欄を運ぶ。
/// SwiftUIの動きは1コマずつアプリが計算するので、忙しいとキーボードに置いていかれる。
/// 先に最後の位置へ移しておき、「元の位置からの戻り」をキーボードと同時にiOSの描画側へ渡すと、アプリが止まっていても一緒に動く
@MainActor private enum Ride {
    /// 運べなかったら false
    static func along(_ spring: CASpringAnimation, rise: CGFloat, in screen: UIView?, scroll: UIScrollView?, move: () -> Void) -> Bool {
        guard abs(rise) > 0.5 else {
            move()
            return true
        }
        guard let screen, screen.window != nil else { return false }
        var before: [ObjectIdentifier: CGRect] = [:]
        func note(_ layer: CALayer) {
            guard layer !== scroll?.layer else { return }
            before[ObjectIdentifier(layer)] = layer.frame
            for child in layer.sublayers ?? [] { note(child) }
        }
        note(screen.layer)
        UIView.performWithoutAnimation {
            move()
            screen.setNeedsLayout()
            screen.layoutIfNeeded()
        }
        var moved: [CALayer] = []
        func find(_ layer: CALayer) {
            guard layer !== scroll?.layer, let old = before[ObjectIdentifier(layer)] else { return }
            let new = layer.frame
            if abs(new.minY - old.minY + rise) < 1 || abs(new.maxY - old.maxY + rise) < 1 {
                moved.append(layer)
                return
            }
            for child in layer.sublayers ?? [] { find(child) }
        }
        find(screen.layer)
        guard !moved.isEmpty else { return false }
        for layer in moved { layer.add(back(spring, "position.y", from: rise), forKey: nil) }
        // 吹き出しは、窓の位置はそのままで、中身だけを動かす
        scroll?.layer.add(back(spring, "bounds.origin.y", from: -rise), forKey: nil)
        return true
    }

    private static func back(_ spring: CASpringAnimation, _ path: String, from: CGFloat) -> CASpringAnimation {
        let motion = CASpringAnimation(keyPath: path)
        motion.mass = spring.mass
        motion.stiffness = spring.stiffness
        motion.damping = spring.damping
        motion.initialVelocity = spring.initialVelocity
        motion.duration = spring.duration
        motion.timingFunction = spring.timingFunction
        motion.fillMode = .backwards
        motion.isAdditive = true
        motion.fromValue = from
        motion.toValue = 0
        return motion
    }
}

/// 持ち上げる。動くあいだ、中身は描き直さない
struct Lift: ViewModifier {
    let dock: Dock
    /// 入力欄が高くなった分も足す。吹き出しに使う
    var addsBar = false

    func body(content: Content) -> some View {
        content.offset(y: -dock.lift - (addsBar ? max(0, dock.bar - Dock.base) : 0))
    }
}

/// スタンプの画面を、見えている高さの分だけ出す
struct PanelShift: ViewModifier {
    let dock: Dock

    func body(content: Content) -> some View {
        // 下の余白の分も、画面の外へ出しておく
        content.offset(y: (1 - dock.panel / max(1, dock.panelHeight)) * (dock.panelHeight + 60))
    }
}

// MARK: キーボードを見張る

/// 画面いっぱいに敷いて、キーボードの上端を伝える
struct KeyboardProbe: UIViewRepresentable {
    let dock: Dock

    func makeUIView(context: Context) -> Probe { Probe(dock: dock) }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        private let dock: Dock
        private let mark: Mark

        init(dock: Dock) {
            self.dock = dock
            mark = Mark()
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            keyboardLayoutGuide.usesBottomSafeArea = false
            mark.translatesAutoresizingMaskIntoConstraints = false
            addSubview(mark)
            NSLayoutConstraint.activate([
                mark.leadingAnchor.constraint(equalTo: leadingAnchor), mark.widthAnchor.constraint(equalToConstant: 1),
                mark.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor), mark.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            mark.changed = { [weak self] in self?.tell() }
        }

        required init?(coder: NSCoder) { nil }

        private func tell() {
            guard let window else { return }
            var height = max(0, mark.bounds.height - window.safeAreaInsets.bottom)
            // 上に開いたシートで打っているときは動かさない
            if height > 0, !isTypingHere { height = 0 }
            dock.setKeyboard(height, spring(height))
        }

        /// キーボードに付いている動きを、そのまま写す。指で動かしているあいだは nil
        private func spring(_ height: CGFloat) -> CASpringAnimation? {
            let found = (mark.layer.animationKeys() ?? []).compactMap { mark.layer.animation(forKey: $0) }
            if let spring = found.compactMap({ $0 as? CASpringAnimation }).last, spring.mass > 0, spring.stiffness > 0 { return spring }
            guard UIView.inheritedAnimationDuration > 0 || abs(height - dock.keyboard) > 120 else { return nil }
            let spring = CASpringAnimation()
            spring.mass = 3
            spring.stiffness = 1000
            spring.damping = 109.5
            spring.duration = spring.settlingDuration
            return spring
        }

        private var isTypingHere: Bool {
            guard let field = UIResponder.first as? UIView, let screen = owner?.view else { return true }
            return field.isDescendant(of: screen)
        }
    }

    final class Mark: UIView {
        var changed: () -> Void = {}
        private var last = CGFloat.zero

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.height != last else { return }
            last = bounds.height
            changed()
        }
    }
}

extension UIView {
    /// この部品が入っている画面
    var owner: UIViewController? {
        var next: UIResponder? = self
        while let now = next {
            if let screen = now as? UIViewController { return screen }
            next = now.next
        }
        return nil
    }
}

extension UIResponder {
    private static weak var found: UIResponder?

    /// いま文字を打っている部品
    @MainActor static var first: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(tellFirst), to: nil, from: nil, for: nil)
        return found
    }

    @objc private func tellFirst() { UIResponder.found = self }
}

// MARK: 指で引き下げる

/// 入力欄の後ろに敷く。入力欄を下へ引くと、キーボードやスタンプの画面が指について下がる。
/// iOSの「指で閉じる」動きはスクロールする部品にしか付かないので、見えないスクロールに指の動きだけを渡す
struct BarDrag: UIViewRepresentable {
    let dock: Dock
    let close: () -> Void

    func makeUIView(context: Context) -> Pad { Pad(dock: dock) }
    func updateUIView(_ view: Pad, context: Context) { view.close = close }
    static func dismantleUIView(_ view: Pad, coordinator: ()) { view.detach() }

    final class Pad: UIScrollView {
        private let dock: Dock
        fileprivate var close: () -> Void = {}
        private var start: CGFloat = 0

        init(dock: Dock) {
            self.dock = dock
            super.init(frame: .zero)
            backgroundColor = .clear
            scrollsToTop = false
            alwaysBounceVertical = true
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            keyboardDismissMode = .interactive
            panGestureRecognizer.maximumNumberOfTouches = 1
            panGestureRecognizer.addTarget(self, action: #selector(pulled))
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { dock.pad = self }
            if window == nil { detach() } else if let screen = owner?.view, panGestureRecognizer.view !== screen { screen.addGestureRecognizer(panGestureRecognizer) }
        }

        fileprivate func detach() { panGestureRecognizer.view?.removeGestureRecognizer(panGestureRecognizer) }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard recognizer === panGestureRecognizer else { return super.gestureRecognizerShouldBegin(recognizer) }
            let point = panGestureRecognizer.location(in: self), speed = panGestureRecognizer.velocity(in: self)
            guard bounds.insetBy(dx: 0, dy: -12).contains(point), dock.lift > 0, speed.y > 0, speed.y > abs(speed.x) * 1.3 else { return false }
            // 長い文を上へ戻しているあいだは閉じない
            var touched = panGestureRecognizer.view?.hitTest(panGestureRecognizer.location(in: panGestureRecognizer.view), with: nil)
            while let view = touched {
                if let text = view as? UITextView, text.contentOffset.y > 1 { return false }
                touched = view.superview
            }
            start = dock.lift
            // 指を置いた所から動き出すようにする
            if let window { keyboardLayoutGuide.keyboardDismissPadding = max(0, window.bounds.height - window.safeAreaInsets.bottom - dock.keyboard - convert(point, to: window).y) }
            return true
        }

        @objc private func pulled(_ pan: UIPanGestureRecognizer) {
            let distance = pan.translation(in: self).y, speed = pan.velocity(in: self).y
            let isPanel = dock.panel > 0 && dock.keyboard < 1
            switch pan.state {
            case .changed: if isPanel { dock.pullPanel(distance) }
            case .ended, .cancelled, .failed:
                if isPanel {
                    if pan.state == .ended, speed > 500 || distance > dock.panelHeight * 0.35 { close() } else { dock.settlePanel() }
                } else if pan.state == .ended, distance > 30, speed > -100, dock.keyboard >= start - 2 {
                    // iOSが動かさなかったときは、離したときに閉じる
                    close()
                }
            default: break
            }
        }
    }
}

/// 中に置いて、自分が入っているスクロールを見つける
struct ScrollFinder: UIViewRepresentable {
    let talk: Talk

    func makeUIView(context: Context) -> Finder { Finder(talk: talk) }
    func updateUIView(_ view: Finder, context: Context) {}

    final class Finder: UIView {
        private let talk: Talk
        private var dock: Dock { talk.dock }
        private var size: NSKeyValueObservation?
        private var clock: CADisplayLink?
        private var until: CFTimeInterval = 0

        init(talk: Talk) {
            self.talk = talk
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var parent = superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            guard let scroll = parent as? UIScrollView, window != nil else { return stop() }
            dock.scroll = scroll
            talk.menu.attach(to: scroll)
            guard dock.isSettling, clock == nil else { return }
            size = scroll.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.dock.settle() } }
            until = CACurrentMediaTime() + 1.2
            let clock = CADisplayLink(target: self, selector: #selector(tick))
            clock.add(to: .main, forMode: .common)
            self.clock = clock
        }

        @objc private func tick() {
            dock.settle()
            if CACurrentMediaTime() > until { dock.isSettling = false }
            if !dock.isSettling { stop() }
        }

        private func stop() {
            clock?.invalidate()
            clock = nil
            size = nil
        }
    }
}
