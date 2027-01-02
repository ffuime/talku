import SwiftUI

/// いまの状況をワンタップで知らせる列。もう一度押すと終わる
struct StatusChips: View {
    private let store = Store.shared
    @State private var isNaming = false
    @State private var label = ""

    var body: some View {
        let now = store.me?.status
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(StatusKind.allCases) { kind in
                    chip(kind, isOn: now?.kind == kind, title: now?.kind == kind ? now?.title ?? kind.title : kind.title)
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .sensoryFeedback(.selection, trigger: now?.id) { _, _ in Prefs.now.vibrates }
        .alert("いまの状況", isPresented: $isNaming) {
            TextField("映画", text: $label)
            Button("始める") {
                let text = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10))
                if !text.isEmpty { store.startStatus(.other, label: text) }
            }
            Button("キャンセル", role: .cancel) {}
        }
    }

    private func chip(_ kind: StatusKind, isOn: Bool, title: String) -> some View {
        Button {
            if isOn, let id = store.me?.status?.id {
                Task { await store.endStatus(id) }
            } else if kind == .other {
                label = ""
                isNaming = true
            } else {
                store.startStatus(kind)
            }
        } label: {
            HStack(spacing: 6) {
                QIcon(name: kind.icon, style: isOn ? .fill : .outline, size: 18)
                Text(title).font(.ui(.subheadline, .medium))
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(isOn ? Color.brandFill : Color.primary.opacity(0.05), in: .capsule)
            .overlay { Capsule().strokeBorder(isOn ? Color.brandFill : Color.primary.opacity(0.14)) }
            .contentShape(.capsule)
            .animation(.snappy(duration: 0.22), value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

