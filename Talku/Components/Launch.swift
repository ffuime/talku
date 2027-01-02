import SwiftUI

/// 送った瞬間の、入力欄の場所。ここから吹き出しが飛び出す
struct Launch: Equatable {
    let id: String
    let field: CGRect
    /// 文字は、入力欄の幅のまま出て、縮みながら離れる
    let isText: Bool
}

/// 飛び出す途中の形。iMessageの送信の動きを1コマずつ測って、合わせた
struct Flight {
    /// 入力欄の幅まで、どれだけ広がっているか
    var stretch = 0.0
    /// 入力欄まで、あとどれだけ近いか。1で入力欄の上、0で行き先
    var depth = 0.0
    var scale = 1.0

    static let rest = Flight()

    static func start(_ launch: Launch?) -> Flight {
        guard let launch else { return rest }
        return Flight(stretch: launch.isText ? 1 : 0, depth: 1, scale: launch.isText ? 1 : 0.7)
    }

    @KeyframesBuilder<Flight> static func path(_ launch: Launch?) -> some Keyframes<Flight> {
        let isText = launch?.isText == true
        KeyframeTrack(\.stretch) {
            CubicKeyframe(isText ? 0.63 : 0, duration: 0.05)
            CubicKeyframe(isText ? 0.12 : 0, duration: 0.05)
            CubicKeyframe(0, duration: 0.05)
        }
        KeyframeTrack(\.depth) {
            CubicKeyframe(0.89, duration: 0.05)
            CubicKeyframe(0.61, duration: 0.05)
            CubicKeyframe(0.2, duration: 0.1)
            CubicKeyframe(0.055, duration: 0.05)
            CubicKeyframe(-0.03, duration: 0.1)
            CubicKeyframe(0, duration: 0.15)
        }
        KeyframeTrack(\.scale) {
            CubicKeyframe(isText ? 0.88 : 0.72, duration: 0.05)
            CubicKeyframe(isText ? 0.8 : 0.74, duration: 0.05)
            CubicKeyframe(0.765, duration: 0.05)
            CubicKeyframe(0.863, duration: 0.1)
            CubicKeyframe(0.96, duration: 0.1)
            CubicKeyframe(1.012, duration: 0.1)
            CubicKeyframe(1, duration: 0.15)
        }
    }
}

/// 飛び出してからの時間。描くのが間に合わなくても、途中の形を飛ばさない
final class FlightClock {
    /// 1コマで進める、いちばん長い秒数
    private let step: Double
    private var last: Date?
    private var elapsed = 0.0

    init(step: Double = 1.0 / 40) { self.step = step }

    func tick(_ now: Date) -> Double {
        if let last { elapsed += min(max(0, now.timeIntervalSince(last)), step) }
        last = now
        return elapsed
    }
}

/// 送ったばかりの吹き出しを、入力欄から飛び出させる
struct Launched<Bubble: View>: View {
    @State private var launch: Launch?
    @State private var clock = FlightClock()
    @State private var isDone = false
    private let bubble: (_ launch: Launch?, _ stretch: Double) -> Bubble

    init(_ launch: Launch?, @ViewBuilder bubble: @escaping (_ launch: Launch?, _ stretch: Double) -> Bubble) {
        _launch = State(initialValue: UIAccessibility.isReduceMotionEnabled ? nil : launch)
        self.bubble = bubble
    }

    var body: some View {
        if let launch {
            let path = KeyframeTimeline(initialValue: Flight.start(launch)) { Flight.path(launch) }
            TimelineView(.animation(paused: isDone)) { context in
                let time = clock.tick(context.date), hasLanded = isDone || time >= path.duration
                flying(launch, hasLanded ? .rest : path.value(time: time))
                    .onChange(of: hasLanded) { if hasLanded { isDone = true } }
            }
        } else {
            bubble(nil, 0)
        }
    }

    private func flying(_ launch: Launch, _ flight: Flight) -> some View {
        bubble(launch, flight.stretch)
            .scaleEffect(flight.scale, anchor: .trailing)
            .visualEffect { view, place in
                let frame = place.frame(in: .global), field = flight.depth == 0 ? frame : launch.field
                return view.offset(x: (field.maxX - frame.maxX) * flight.depth, y: (field.midY - frame.midY) * flight.depth)
            }
    }
}
