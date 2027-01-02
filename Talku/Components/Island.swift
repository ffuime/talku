import SwiftData
import SwiftUI

/// 中身を、外の NavigationStack から切り離して置く。
/// 切り離さないと、中の NavigationStack が外のものとまとめられ、ツールバーが消えて、画面を移ると落ちる
struct Island<Content: View>: UIViewControllerRepresentable {
    @ViewBuilder let content: Content

    func makeUIViewController(context: Context) -> UIHostingController<AnyView> {
        let host = UIHostingController(rootView: view(context.environment))
        host.view.backgroundColor = .clear
        return host
    }

    func updateUIViewController(_ host: UIHostingController<AnyView>, context: Context) { host.rootView = view(context.environment) }

    /// 環境は自動では渡らない。丸ごと渡すと移動の情報まで入るので、使うものだけにする
    private func view(_ outer: EnvironmentValues) -> AnyView {
        AnyView(content
            .environment(\.modelContext, outer.modelContext)
            .environment(\.scenePhase, outer.scenePhase)
            .environment(\.locale, outer.locale)
            .environment(\.font, outer.font)
            .environment(\.openURL, outer.openURL))
    }
}
