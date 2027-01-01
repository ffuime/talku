import ActivityKit
import Foundation
import LocalAuthentication

/// 自分の状況を出すライブアクティビティ
@MainActor enum Live {
    static func start(_ status: Status) {
        if ActivityAuthorizationInfo().areActivitiesEnabled {
            let attributes = StatusAttributes(id: status.id, kind: status.kind, label: status.label, start: Date(milliseconds: status.at))
            _ = try? Activity.request(attributes: attributes, content: .init(state: .init(), staleDate: nil))
        }
        Task { await end(except: status.id) }
    }

    static func end(except id: String?) async {
        for activity in Activity<StatusAttributes>.activities where activity.attributes.id != id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

/// ロックしたルームの認証。Face IDが使えなければパスコードになる
@MainActor @Observable
final class Guard {
    static let shared = Guard()
    /// 開けたルーム。アプリを離れたらまた閉じる
    private(set) var opened: Set<String> = []
    @ObservationIgnored var alwaysPasses = false

    func isOpen(_ room: Room) -> Bool { !room.isLocked || opened.contains(room.id) }

    func open(_ room: Room) async -> Bool {
        if isOpen(room) { return true }
        guard await pass("「\(room.name)」を開きます") else { return false }
        opened.insert(room.id)
        return true
    }

    func pass(_ reason: String) async -> Bool {
        if alwaysPasses { return true }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            Store.shared.notice = "iPhoneにパスコードを設定すると、ロックしたルームを開けます。"
            return false
        }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    func closeAll() { opened.removeAll() }
}
