import SwiftUI

/// ルームの新規作成と編集
struct RoomEditor: View {
    let room: Room?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var icon: String
    @State private var tint: Tint
    @State private var isLocked: Bool
    @State private var search = ""

    init(room: Room?) {
        self.room = room
        _name = State(initialValue: room?.name ?? "")
        _icon = State(initialValue: room?.icon ?? "message-heart")
        _tint = State(initialValue: room?.tint ?? .brand)
        _isLocked = State(initialValue: room?.isLocked ?? false)
    }

    private var cleanName: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        RoomIcon(icon: icon, tint: tint, size: 52)
                        TextField("ルームの名前", text: $name).font(.title3.weight(.semibold))
                    }
                    Toggle(isOn: $isLocked) { RowLabel(title: "ロック", icon: "lock-4") }
                }
                Section("カラー") { TintGrid(selection: $tint) }
                Section("アイコン") {
                    HStack(spacing: 10) {
                        QIcon(name: "search", size: 20).foregroundStyle(.secondary)
                        TextField("アイコンを検索", text: $search).autocorrectionDisabled().submitLabel(.search)
                    }
                    let icons = IconCatalog.search(search)
                    if icons.isEmpty {
                        Text("見つかりませんでした").foregroundStyle(.secondary)
                    } else {
                        IconGrid(icons: icons, style: .duotone, tint: tint, selection: $icon)
                            .frame(minHeight: search.isEmpty ? nil : 320, alignment: .top)
                            .listRowSeparator(.hidden, edges: .bottom)
                    }
                }
            }
            .tint(Color.brand)
            .navigationTitle(room == nil ? "新規ルームを作成" : "編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CloseButton { dismiss() }
                ToolbarItem(placement: .topBarTrailing) {
                    ConfirmButton(title: "保存", action: save).disabled(cleanName.isEmpty)
                }
            }
        }
        .tint(Color.primary)
    }

    private func save() {
        Task {
            if let room, room.isLocked, !isLocked, await !Guard.shared.pass("「\(room.name)」のロックを外します") { return }
            withAnimation { Store.shared.save(room, name: cleanName, icon: icon, tint: tint, isLocked: isLocked) }
            dismiss()
        }
    }
}
