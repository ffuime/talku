import SwiftUI

/// 読んでいる日の日付を、上に貼り付ける。次の日が来ると、押し出されて入れ替わる。
/// 行は下から順に作られていくので、iOSの固定見出しは使わず、上の端にかかっている行から日付を受け取る
@MainActor @Observable
final class DayPin {
    /// 貼り付いた日付の、文字の上の余白と、下の余白
    static let inset: CGFloat = 6, tail: CGFloat = 26
    /// 区切りの行の、日付の文字までの高さ
    nonisolated static let lead: CGFloat = 18

    struct Place: Equatable {
        /// この行が、上の端にかかっている
        var isHolding = false
        /// 行の中の日付が、貼り付く所を過ぎた
        var isPast = false
        /// 前の日付を押し上げる高さ
        var push: CGFloat = 0
        /// 日付の背景の濃さ。貼り付いた所から離れるほど濃くなる
        var depth: CGFloat = 1
    }

    /// 貼り付いたときの、文字の上端
    var line: CGFloat = 0
    private(set) var day: String?
    private(set) var push: CGFloat = 0
    private(set) var depth: CGFloat = 1
    @ObservationIgnored private var holder: String?
    @ObservationIgnored private var pusher: String?

    nonisolated static func place(_ frame: CGRect, hasDay: Bool, line: CGFloat, tail: CGFloat) -> Place {
        let top = frame.minY + (hasDay ? lead : 0)
        return Place(isHolding: top <= line && line < frame.maxY, isPast: hasDay && top <= line,
                     push: hasDay && frame.minY > line ? max(0, line + tail - frame.minY) : 0,
                     depth: hasDay ? min(1, max(0, (line - top) / 14)) : 1)
    }

    func update(_ id: String, _ name: String?, _ place: Place) {
        if place.isHolding {
            holder = id
            if day != name { day = name }
            if depth != place.depth { depth = place.depth }
        } else if holder == id {
            holder = nil
            if day != nil { day = nil }
        }
        if place.push > 0 {
            pusher = id
            push = place.push
        } else if pusher == id {
            pusher = nil
            push = 0
        }
    }
}

/// トークの上の端に貼り付く日付
struct DayBadge: View {
    let pin: DayPin

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { pin.line = $0 + 4 + DayPin.inset }
            if let day = pin.day {
                Text(day)
                    .font(.ui(.caption, .medium))
                    .foregroundStyle(.secondary)
                    .contentTransition(.identity)
                    .padding(.horizontal, 12)
                    .padding(.vertical, DayPin.inset)
                    .background {
                        // 後ろを通る文字と重なっても読めるように、少しだけ地の色を足す
                        Color.clear.glassEffect(.regular.tint(Color.page.opacity(0.5)), in: .capsule).opacity(pin.depth)
                    }
                    .padding(.top, 4)
                    .offset(y: -pin.push)
                    .opacity(1 - pin.push / DayPin.tail)
                    .accessibilityIdentifier("day-pin")
                    // 流れてきた日付と同じ場所で入れ替わるので、動きは付けない
                    .transition(.identity)
            }
        }
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
    }
}
