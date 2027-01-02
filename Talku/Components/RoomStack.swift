import SwiftData
import SwiftUI

/// タブの画面の上に、ルームを重ねる。タブバーは下の画面に残る。
/// SwiftUI の NavigationStack を外側に置くと、タブの中の NavigationStack とまとめられて落ちるので、外側だけ UIKit で作る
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
        navigation.isNavigationBarHidden = true
        navigation.navigationBar.tintColor = .label
        navigation.delegate = context.coordinator
        context.coordinator.navigation = navigation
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
            // ルーム名を、戻るボタンの隣に並べる
            navigationItem.leftItemsSupplementBackButton = true
        }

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

        init(_ stack: RoomStack) { self.stack = stack }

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

        func navigationController(_ navigation: UINavigationController, willShow next: UIViewController, animated: Bool) {
            navigation.setNavigationBarHidden(!(next is RoomHost), animated: animated)
            // 指で戻しかけてやめたら、元に戻す
            navigation.transitionCoordinator?.animate(alongsideTransition: nil) { [weak navigation] context in
                guard context.isCancelled, let navigation else { return }
                navigation.setNavigationBarHidden(!(navigation.topViewController is RoomHost), animated: false)
            }
        }

        func navigationController(_ navigation: UINavigationController, didShow next: UIViewController, animated: Bool) {
            let now = navigation.viewControllers.compactMap { ($0 as? RoomHost)?.id }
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
