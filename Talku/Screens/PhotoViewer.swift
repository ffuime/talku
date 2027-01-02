import Photos
import SwiftUI

/// 写真が画面のどこに出ているか。大きく開くときはそこから広がり、閉じるときはそこへ戻る
@MainActor @Observable
final class Spots {
    @ObservationIgnored var frames: [String: CGRect] = [:]
    /// 大きく開いている写真。元の場所では隠しておく
    var hidden: String?
    let radius: CGFloat
    /// 小さく出しているときの、画像の細かさ
    let pixel: CGFloat

    init(radius: CGFloat, pixel: CGFloat) {
        self.radius = radius
        self.pixel = pixel
    }
}

/// 押すと大きく開く写真
struct PhotoTile: View {
    let line: Line
    let spots: Spots
    let size: CGSize
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            FileImage(key: line.data.key ?? "", maxPixel: spots.pixel)
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .background(Color.partnerBubble)
                .clipShape(.rect(cornerRadius: spots.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(spots.hidden == line.id ? 0 : 1)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { spots.frames[line.id] = $0 }
        .onDisappear { spots.frames[line.id] = nil }
        .accessibilityLabel("写真")
        .accessibilityIdentifier("photo")
    }
}

/// 動きを付けずに、状態だけを変える。写真を開く動きは PhotoViewer が自分で付ける
@MainActor func withoutAnimation(_ change: () -> Void) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, change)
}

/// 写真を大きく見る画面。横へ送ると前後の写真、ほかの向きへ払うと閉じる
struct PhotoViewer: View {
    /// 古い順
    let photos: [Line]
    let spots: Spots
    /// 保存の隣のボタン。押すと、閉じてから picked を呼ぶ
    let next: (title: String, icon: String)
    /// 別の写真へめくった
    let moved: (Line) -> Void
    /// 閉じる動きが終わった
    let closed: () -> Void
    let picked: (Line) -> Void

    @Environment(\.scenePhase) private var phase
    @State private var current: String?
    /// 開ききっているか。false なら元の場所にある
    @State private var isOpen = false
    /// 開く、閉じる、指で動かすあいだは、めくる画面の代わりに1枚だけを動かす
    @State private var isFlying = true
    @State private var isClosing = false
    @State private var home: CGRect?
    @State private var drag = CGSize.zero
    @State private var showsBars = true
    @State private var isZoomed = false
    @State private var saved: String?
    @State private var problem: String?
    @State private var size = CGSize.zero

    /// ルームの写真をめくる
    init(room: Room, start: Line, spots: Spots, moved: @escaping (Line) -> Void, closed: @escaping () -> Void, picked: @escaping (Line) -> Void) {
        self.init(photos: Store.shared.lines(in: room) { $0.kind == .image && !$0.isScheduled }.reversed(), start: start, spots: spots, next: ("返信", "reply"),
                  moved: moved, closed: closed, picked: picked)
    }

    init(photos: [Line], start: Line, spots: Spots, next: (title: String, icon: String), moved: @escaping (Line) -> Void, closed: @escaping () -> Void, picked: @escaping (Line) -> Void) {
        self.photos = photos.contains { $0.id == start.id } ? photos : [start]
        self.spots = spots
        self.next = next
        self.moved = moved
        self.closed = closed
        self.picked = picked
        _current = State(initialValue: start.id)
        _home = State(initialValue: spots.frames[start.id])
    }

    private var line: Line { photos.first { $0.id == current } ?? photos[0] }
    private var distance: CGFloat { hypot(drag.width, drag.height) }

    var body: some View {
        ZStack {
            GeometryReader { geo in
                ZStack {
                    Color.black.opacity(isOpen ? max(0.15, 1 - distance / 380) : 0)
                    pages(geo.size).animation(nil) { $0.opacity(isFlying ? 0 : 1) }
                    flying(geo.size).animation(nil) { $0.opacity(isFlying ? 1 : 0) }.allowsHitTesting(false)
                }
                .contentShape(.rect)
                .gesture(DismissPan(isOn: !isZoomed && !isClosing, isFirst: current == photos.first?.id, isLast: current == photos.last?.id) { move in
                    if !isFlying { isFlying = true }
                    drag = move
                } ended: { move, speed in
                    if hypot(move.width, move.height) > 90 || hypot(speed.x, speed.y) > 650 { close() } else { settle() }
                })
                .onChange(of: geo.size, initial: true) { size = geo.size }
                .onAppear { open() }
            }
            .ignoresSafeArea()
            bars
            // アプリの切り替え画面に、ロックしたルームの写真を出さない
            if phase != .active, Store.shared.room(line.roomID)?.isLocked == true {
                Color.page.overlay { QIcon(name: "lock-4", style: .fill, size: 44).foregroundStyle(.tertiary) }.ignoresSafeArea()
            }
        }
        .statusBarHidden(isOpen && !showsBars)
        .onChange(of: current) {
            guard current != nil else { return }
            isZoomed = false
            spots.hidden = current
            moved(line)
        }
        .alert(problem ?? "", isPresented: $problem.isPresent()) { Button("OK") {} }
    }

    // MARK: 開く・閉じる

    private func open() {
        guard !isOpen, !isClosing else { return }
        spots.hidden = current
        withAnimation(.spring(duration: 0.36, bounce: 0.12)) { isOpen = true } completion: { if drag == .zero, !isClosing { isFlying = false } }
    }

    private func settle() {
        withAnimation(.spring(duration: 0.32, bounce: 0.2)) { drag = .zero } completion: { if drag == .zero, !isClosing { isFlying = false } }
    }

    private func close(then next: (() -> Void)? = nil) {
        guard !isClosing else { return }
        isClosing = true
        isFlying = true
        // 元の場所が画面の外なら、その場で消える
        home = spots.frames[line.id].flatMap { $0.intersects(CGRect(origin: .zero, size: size).insetBy(dx: 0, dy: 40)) ? $0 : nil }
        withAnimation(.spring(duration: 0.34, bounce: 0.1)) {
            isOpen = false
            drag = .zero
        } completion: {
            withoutAnimation {
                spots.hidden = nil
                closed()
            }
            next?()
        }
    }

    /// 画面に収めたときの場所
    private func full(_ size: CGSize) -> CGRect {
        let width = max(1, line.data.width ?? 1), height = max(1, line.data.height ?? 1)
        let scale = min(size.width / width, size.height / height)
        let box = CGSize(width: width * scale, height: height * scale)
        return CGRect(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2, width: box.width, height: box.height)
    }

    private func flying(_ size: CGSize) -> some View {
        let full = full(size), shrink = 1 - min(0.35, distance / 1000)
        let box: CGRect = if isOpen {
            CGRect(x: full.midX - full.width * shrink / 2 + drag.width, y: full.midY - full.height * shrink / 2 + drag.height,
                   width: full.width * shrink, height: full.height * shrink)
        } else {
            home ?? full.insetBy(dx: full.width * 0.2, dy: full.height * 0.2)
        }
        let key = line.data.key ?? ""
        return Color.white.opacity(0.08)
            .overlay {
                if let image = Files.cached(key, ZoomView.pixel) ?? Files.cached(key, spots.pixel) { Image(uiImage: image).resizable().scaledToFill() }
            }
            .frame(width: box.width, height: box.height)
            .clipShape(.rect(cornerRadius: isOpen ? min(18, distance / 6) : spots.radius))
            .opacity(!isOpen && home == nil ? 0 : 1)
            .position(x: box.midX, y: box.midY)
    }

    // MARK: めくる

    private func pages(_ size: CGSize) -> some View {
        Pager(photos: photos, current: $current, preview: spots.pixel, isZoomed: isZoomed) { isZoomed = $0 } tapped: {
            withAnimation(.easeInOut(duration: 0.2)) { showsBars.toggle() }
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: ボタン

    private var bars: some View {
        let isShown = isOpen && showsBars && drag == .zero
        return VStack {
            HStack {
                Button { close() } label: { QIcon(name: "close", size: 24).frame(width: 46, height: 46).contentShape(.circle) }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("閉じる")
                Spacer()
            }
            .overlay {
                VStack(spacing: 1) {
                    Text(Store.shared.people[line.authorID]?.name ?? "").font(.ui(.subheadline, .semibold))
                    Text(line.sentAt.fullLabel).font(.ui(.caption)).opacity(0.75)
                }
                .lineLimit(1)
                .padding(.horizontal, 60)
                .shadow(color: .black.opacity(0.5), radius: 4)
            }
            Spacer()
            HStack(spacing: 0) {
                barButton("保存", saved == line.id ? "check" : "download") { save() }
                barButton(next.title, next.icon) {
                    let line = line
                    close { picked(line) }
                }
            }
            .padding(.horizontal, 6)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .opacity(isShown ? 1 : 0)
        .animation(.easeInOut(duration: 0.18), value: isShown)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
    }

    private func barButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            QIcon(name: icon, size: 24).frame(width: 64, height: 50).contentShape(.rect)
        }
        .accessibilityLabel(title)
    }

    private func save() {
        let line = line
        Task {
            guard let key = line.data.key, let url = await Files.load(key), let data = try? Data(contentsOf: url) else {
                problem = "写真を取り出せませんでした。"
                return
            }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                problem = "「設定」でTalkuの写真への追加をオンにすると、保存できます。"
                return
            }
            do {
                try await Self.add(data)
                withAnimation { saved = line.id }
                Haptic.success()
            } catch { problem = "保存できませんでした。" }
        }
    }

    nonisolated private static func add(_ data: Data) async throws {
        try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil) }
    }
}

/// 横へ送って、前後の写真をめくる。開く写真をはじめに決めておけるので、別の写真が出ることはない
private struct Pager: UIViewControllerRepresentable {
    let photos: [Line]
    @Binding var current: String?
    let preview: CGFloat
    let isZoomed: Bool
    let zoomed: (Bool) -> Void
    let tapped: () -> Void

    final class Page: UIViewController {
        let id: String
        let zoom = ZoomView()

        init(_ line: Line, _ preview: CGFloat) {
            id = line.id
            super.init(nibName: nil, bundle: nil)
            zoom.show(line.data.key ?? "", preview)
        }

        required init?(coder: NSCoder) { nil }

        override func loadView() { view = zoom }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            zoom.setZoomScale(1, animated: false)
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var pager: Pager

        init(_ pager: Pager) { self.pager = pager }

        func page(_ line: Line) -> Page {
            let page = Page(line, pager.preview)
            page.zoom.zoomed = { [weak self] in self?.pager.zoomed($0) }
            page.zoom.tapped = { [weak self] in self?.pager.tapped() }
            return page
        }

        private func beside(_ screen: UIViewController, _ step: Int) -> UIViewController? {
            guard let id = (screen as? Page)?.id, let index = pager.photos.firstIndex(where: { $0.id == id }),
                  pager.photos.indices.contains(index + step) else { return nil }
            return page(pager.photos[index + step])
        }

        func pageViewController(_ screen: UIPageViewController, viewControllerBefore page: UIViewController) -> UIViewController? { beside(page, -1) }
        func pageViewController(_ screen: UIPageViewController, viewControllerAfter page: UIViewController) -> UIViewController? { beside(page, 1) }

        func pageViewController(_ screen: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted: Bool) {
            guard transitionCompleted, let id = (screen.viewControllers?.first as? Page)?.id, id != pager.current else { return }
            pager.current = id
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let screen = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 20])
        screen.view.backgroundColor = .clear
        screen.dataSource = context.coordinator
        screen.delegate = context.coordinator
        if let line = photos.first(where: { $0.id == current }) ?? photos.first {
            screen.setViewControllers([context.coordinator.page(line)], direction: .forward, animated: false)
        }
        return screen
    }

    func updateUIViewController(_ screen: UIPageViewController, context: Context) {
        context.coordinator.pager = self
        // 大きくしているあいだは、めくらずに写真の中を動かす
        for case let scroll as UIScrollView in screen.view.subviews where scroll.isScrollEnabled == isZoomed { scroll.isScrollEnabled = !isZoomed }
    }
}

/// 1枚の写真。つまむか2回押すと大きくなる
private final class ZoomView: UIScrollView, UIScrollViewDelegate {
    static let pixel: CGFloat = 2048

    var zoomed: (Bool) -> Void = { _ in }
    var tapped: () -> Void = {}

    private let picture = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var key: String?
    private var laid = CGSize.zero
    private var wasZoomed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        maximumZoomScale = 5
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        backgroundColor = .clear
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = "写真"
        picture.accessibilityTraits = .image
        spinner.color = .white
        spinner.hidesWhenStopped = true
        addSubview(picture)
        addSubview(spinner)
        let twice = UITapGestureRecognizer(target: self, action: #selector(tapTwice)), once = UITapGestureRecognizer(target: self, action: #selector(tapOnce))
        twice.numberOfTapsRequired = 2
        once.require(toFail: twice)
        addGestureRecognizer(twice)
        addGestureRecognizer(once)
        // 大きくしていないときは、めくる動きと閉じる動きに譲る
        panGestureRecognizer.isEnabled = false
    }

    required init?(coder: NSCoder) { nil }

    func show(_ key: String, _ preview: CGFloat) {
        guard self.key != key else { return }
        self.key = key
        set(Files.cached(key, ZoomView.pixel) ?? Files.cached(key, preview))
        if picture.image == nil { spinner.startAnimating() }
        Task { [weak self] in
            let image = await Files.image(key, maxPixel: ZoomView.pixel)
            guard let self, self.key == key else { return }
            spinner.stopAnimating()
            if let image { set(image) }
        }
    }

    private func set(_ image: UIImage?) {
        let isFirst = picture.image == nil
        picture.image = image
        if isFirst || zoomScale == 1 { fit() }
    }

    private func fit() {
        guard let size = picture.image?.size, size.width > 0, size.height > 0, bounds.width > 0 else { return }
        zoomScale = 1
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        picture.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        contentSize = picture.frame.size
        center()
    }

    private func center() {
        picture.center = CGPoint(x: max(contentSize.width, bounds.width) / 2, y: max(contentSize.height, bounds.height) / 2)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        guard laid != bounds.size else { return }
        laid = bounds.size
        fit()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        let isZoomed = zoomScale > 1.01
        panGestureRecognizer.isEnabled = isZoomed
        guard isZoomed != wasZoomed else { return }
        wasZoomed = isZoomed
        let tell = zoomed
        Task { @MainActor in tell(isZoomed) }
    }

    @objc private func tapOnce() { tapped() }

    @objc private func tapTwice(_ tap: UITapGestureRecognizer) {
        if zoomScale > 1.01 { return setZoomScale(1, animated: true) }
        let point = tap.location(in: picture), size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

/// 閉じるための動き。縦へはいつでも、横へは端の写真からさらに外へ払ったときだけ受け取る
private struct DismissPan: UIGestureRecognizerRepresentable {
    let isOn: Bool
    let isFirst: Bool
    let isLast: Bool
    let changed: (CGSize) -> Void
    let ended: (CGSize, CGPoint) -> Void

    init(isOn: Bool, isFirst: Bool, isLast: Bool, changed: @escaping (CGSize) -> Void, ended: @escaping (CGSize, CGPoint) -> Void) {
        self.isOn = isOn
        self.isFirst = isFirst
        self.isLast = isLast
        self.changed = changed
        self.ended = ended
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isFirst = false
        var isLast = false

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.y) > abs(speed.x) || (isFirst && speed.x > 0) || (isLast && speed.x < 0)
        }

        /// めくる動きは、こちらが受け取らないと決まってから始める
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        updateUIGestureRecognizer(pan, context: context)
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isFirst = isFirst
        context.coordinator.isLast = isLast
        if pan.isEnabled != isOn { pan.isEnabled = isOn }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let move = pan.translation(in: pan.view), size = CGSize(width: move.x, height: move.y)
        switch pan.state {
        case .began, .changed: changed(size)
        case .ended: ended(size, pan.velocity(in: pan.view))
        case .cancelled, .failed: ended(.zero, .zero)
        default: break
        }
    }
}
