import SwiftUI

/// トークのいちばん下と入力欄のあいだに、空白を作らない。
/// キーボードが出たときなどに、iOSが送りすぎて吹き出しが画面の外へ出ることがある。そのとき、実際の位置を測って戻す
@MainActor
final class BottomKeeper {
    /// 入力欄の上端。画面の上から
    var barTop: CGFloat = 0 { didSet { if barTop != oldValue { check() } } }

    fileprivate weak var marker: UIView?
    fileprivate weak var scroll: UIScrollView? { didSet { watch() } }
    private var watching: NSKeyValueObservation?
    private var waiting: Task<Void, Never>?

    private func watch() {
        watching = scroll?.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.check() } }
    }

    func check() {
        guard waiting == nil else { return }
        waiting = Task { [weak self] in
            // 高さと位置は別々に変わるので、そろうのを少しだけ待つ
            try? await Task.sleep(for: .milliseconds(40))
            self?.waiting = nil
            self?.fix()
        }
    }

    private func fix() {
        guard let scroll, let marker, scroll.window != nil, barTop > 0, !scroll.isTracking, !scroll.isDragging, !scroll.isDecelerating else { return }
        let gap = barTop - marker.convert(marker.bounds, to: nil).maxY
        let y = max(-scroll.adjustedContentInset.top, scroll.contentOffset.y - gap)
        guard gap > 24, scroll.contentOffset.y - y > 1 else { return }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            scroll.contentOffset.y = y
        }
    }

    /// 中身の下端に置く、見えない目印
    struct Marker: UIViewRepresentable {
        let keeper: BottomKeeper

        func makeUIView(context: Context) -> Mark { Mark() }

        func updateUIView(_ view: Mark, context: Context) { view.keeper = keeper }
    }

    final class Mark: UIView {
        weak var keeper: BottomKeeper?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var parent = superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            keeper?.marker = self
            keeper?.scroll = parent as? UIScrollView
        }
    }
}
