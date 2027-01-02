import SwiftUI

/// ルームの行の長押し。中身を少しだけ見せ、それを押すとそのまま開く。SwiftUIの長押しでは、見本を押したことが分からない
struct RoomPeek: UIViewRepresentable {
    let room: Room
    let isOn: Bool
    let menu: () -> UIMenu
    let open: () -> Void

    func makeUIView(context: Context) -> Marker { Marker() }

    func updateUIView(_ view: Marker, context: Context) { view.peek = self }

    static func dismantleUIView(_ view: Marker, coordinator: ()) { view.detach() }

    /// 行の後ろに敷く、見えない目印。自分が入っているセルに長押しを付ける
    final class Marker: UIView, UIContextMenuInteractionDelegate {
        var peek: RoomPeek?
        private var press: UIContextMenuInteraction?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var cell = superview
            while let view = cell, !(view is UICollectionViewCell) { cell = view.superview }
            guard let cell else { return }
            let press = UIContextMenuInteraction(delegate: self)
            cell.addInteraction(press)
            self.press = press
        }

        func detach() {
            if let press { press.view?.removeInteraction(press) }
            press = nil
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let peek, peek.isOn else { return nil }
            let width = min((window?.bounds.width ?? 390) - 40, 400), style = traitCollection.userInterfaceStyle
            return UIContextMenuConfiguration(identifier: nil) {
                let host = UIHostingController(rootView: RoomPreview(room: peek.room))
                host.view.backgroundColor = UIColor(Color.page)
                host.overrideUserInterfaceStyle = style
                host.preferredContentSize = CGSize(width: width, height: peek.room.isLocked ? 200 : 400)
                return host
            } actionProvider: { _ in peek.menu() }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? { lifted(interaction.view) }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? { lifted(interaction.view) }

        private func lifted(_ cell: UIView?) -> UITargetedPreview? {
            guard let cell, cell.window != nil else { return nil }
            let look = UIPreviewParameters()
            look.backgroundColor = UIColor(Color.page)
            look.visiblePath = UIBezierPath(roundedRect: cell.bounds.insetBy(dx: 8, dy: 1), cornerRadius: 20)
            return UITargetedPreview(view: cell, parameters: look)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                    animator: (any UIContextMenuInteractionAnimating)?) { OpenMenu.shared.isOn = true }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                    animator: (any UIContextMenuInteractionAnimating)?) { OpenMenu.shared.isOn = false }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                    animator: any UIContextMenuInteractionCommitAnimating) {
            let open = peek?.open
            animator.addCompletion { open?() }
        }
    }
}

/// 長押しで見せる、ルームの中身。既読は付けない
private struct RoomPreview: View {
    let room: Room
    @State private var talk: Talk
    @State private var rows: [TalkRow]

    init(room: Room) {
        self.room = room
        _talk = State(initialValue: Talk(room: room))
        _rows = State(initialValue: room.isLocked ? [] : TalkRow.make(Store.shared.recent(in: room, limit: 16), in: room.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            if room.isLocked {
                QIcon(name: "lock-4", style: .fill, size: 44).foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if rows.isEmpty {
                Text("まだありません").font(.ui(.body)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 0) { ForEach(rows) { TalkRowView(row: $0, talk: talk) } }
                            .padding(.horizontal, 10)
                            .padding(.bottom, 12)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .clipped()
            }
        }
        .background { BackdropView(id: room.isLocked ? "" : Backdrop.chosen(room.id)) }
        .allowsHitTesting(false)
        .tint(Color.primary)
        .environment(\.locale, Locale(identifier: "ja_JP"))
        .environment(\.font, Look.shared.font == .system ? nil : .ui(.body))
    }
}
