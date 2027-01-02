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

/// ほかのルームへ移る
@MainActor enum Rooms {
    static var open: (String) -> Void = { _ in }

    static func url(_ id: String) -> URL? { URL(string: "talku://room/\(id)") }
    static func go(_ id: String) { open(id) }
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
        // 相手が掛けたロックなど、まだパスワードがなければ、1度だけ決めるかを訊く
        if !alwaysPasses, !Passcode.shared.isSet, !UserDefaults.standard.bool(forKey: "passcode.offered") {
            UserDefaults.standard.set(true, forKey: "passcode.offered")
            _ = await Passcode.shared.create()
        }
        opened.insert(room.id)
        return true
    }

    /// まずFace ID。通らなければ、決めてあるパスワードを入れてもらう
    func pass(_ reason: String) async -> Bool {
        if alwaysPasses { return true }
        guard Passcode.shared.isSet else { return await passDevice(reason) }
        let context = LAContext()
        context.localizedFallbackTitle = "パスワードを入力"
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
           (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)) == true { return true }
        return await Passcode.shared.ask()
    }

    /// ロックを掛ける前に呼ぶ。パスワードがまだなければ、決めてもらう
    func prepare() async -> Bool {
        if Passcode.shared.isSet || alwaysPasses { return true }
        return await Passcode.shared.create()
    }

    /// Face IDか、iPhoneのパスコード
    func passDevice(_ reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            Store.shared.notice = "iPhoneにパスコードを設定すると、ロックしたルームを開けます。"
            return false
        }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    /// アプリ全体のロックを外す
    func passApp() async -> Bool {
        // iPhoneのパスコードを外したあとに、閉じ込められないようにする
        if !Passcode.shared.isSet, !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) { return true }
        return await pass("Talkuを開きます")
    }

    func closeAll() { opened.removeAll() }
}
