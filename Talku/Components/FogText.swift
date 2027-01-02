import SwiftUI

/// 内容を隠して送られた文。開くまでは、文字が霧になって漂う。開くと、霧が集まって文字に戻る
struct FogText: View {
    private enum Phase {
        /// 霧のまま
        case still
        /// 送ったばかり。文字が霧になっていく
        case fading
        /// この時刻から、霧が晴れていく
        case clearing(Date)
        /// ふつうの文字
        case clear
    }

    /// 晴れきるまでの秒数
    private static let length = 1.1

    let line: Line
    let text: AttributedString
    let color: Color
    /// 霧のあいだはリンクを外すので、代わりに付ける色
    let accent: Color
    let open: () -> Void
    @State private var phase: Phase
    @State private var isSeen = true
    /// 画面に出てから数える。送った直後は、描くのが遅れることがある
    @State private var clock = FlightClock(step: 1.0 / 15)

    /// startsClear は、送った瞬間だけ true。文字のまま飛び出してから、霧になる
    init(line: Line, text: AttributedString, color: Color, accent: Color, startsClear: Bool, open: @escaping () -> Void) {
        self.line = line
        self.text = text
        self.color = color
        self.accent = accent
        self.open = open
        _phase = State(initialValue: !line.isSealed ? .clear : startsClear ? .fading : .still)
    }

    var body: some View {
        content.onChange(of: line.isSealed) {
            guard !line.isSealed else { return phase = .still }
            phase = .clearing(Date())
            Task {
                try? await Task.sleep(for: .seconds(Self.length + 0.1))
                withoutAnimation { if !line.isSealed { phase = .clear } }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if case .clear = phase {
            Text(text).tint(accent)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isSeen)) { context in
                Text(unlinked).textRenderer(Fog(clear: clear(context.date), time: context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000), color: color))
            }
            // 粒が吹き出しからはみ出さないように、端をぼかして切る
            .mask { Rectangle().padding(.horizontal, -9).padding(.vertical, -5).blur(radius: 2) }
            .onScrollVisibilityChange(threshold: 0.01) { isSeen = $0 }
            // 中の文は、読み上げからも隠す
            .accessibilityHidden(true)
            .overlay {
                Color.clear
                    .accessibilityElement()
                    .accessibilityLabel(line.isSealed ? "隠されたメッセージ" : line.text)
                    .accessibilityAddTraits(line.isSealed ? .isButton : [])
                    .accessibilityAction { if line.isSealed { open() } }
            }
        }
    }

    /// 0で霧、1で文字
    private func clear(_ now: Date) -> Double {
        func part(_ start: Date) -> Double { min(1, max(0, now.timeIntervalSince(start) / Self.length)) }
        switch phase {
        case .still: return 0
        // 飛び出して、着いてから
        case .fading: return 1 - min(1, max(0, (clock.tick(now) - 0.6) / Self.length))
        case .clearing(let start): return part(start)
        case .clear: return 1
        }
    }

    private var unlinked: AttributedString {
        var plain = text
        for run in text.runs where run.link != nil {
            plain[run.range].foregroundColor = accent
            plain[run.range].link = nil
        }
        return plain
    }
}

/// 文字を、漂う細かい粒と、うっすらしたもやとして描く
private struct Fog: TextRenderer {
    private static let levels = 6

    let clear: Double
    let time: Double
    let color: Color

    var displayPadding: EdgeInsets { EdgeInsets(top: 9, leading: 13, bottom: 9, trailing: 13) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var glyphs: [Text.Layout.RunSlice] = []
        for line in layout { for run in line { for slice in run { glyphs.append(slice) } } }
        guard !glyphs.isEmpty else { return }
        if clear < 1 {
            drawMist(glyphs, context)
            drawGrains(glyphs, context)
        }
        if clear > 0 { drawText(glyphs, context) }
    }

    /// 文の頭から順に晴れる。0から1
    private func progress(_ index: Int, _ count: Int) -> Double {
        let start = 0.45 * Double(index) / Double(count)
        let raw = min(1, max(0, (clear - start) / 0.55))
        return raw * raw * (3 - 2 * raw)
    }

    private func drawText(_ glyphs: [Text.Layout.RunSlice], _ context: GraphicsContext) {
        guard clear < 1 else {
            for glyph in glyphs { context.draw(glyph) }
            return
        }
        // 長い文は、何文字かずつまとめてぼかす
        let size = max(1, glyphs.count / 60)
        for start in stride(from: 0, to: glyphs.count, by: size) {
            let amount = progress(start, glyphs.count)
            guard amount > 0.01 else { continue }
            var soft = context
            soft.opacity = amount
            if amount < 1 { soft.addFilter(.blur(radius: (1 - amount) * 7)) }
            soft.drawLayer { layer in
                for glyph in glyphs[start..<min(glyphs.count, start + size)] { layer.draw(glyph) }
            }
        }
    }

    private func drawMist(_ glyphs: [Text.Layout.RunSlice], _ context: GraphicsContext) {
        var mist = Path()
        for index in stride(from: 0, to: glyphs.count, by: max(1, glyphs.count / 300)) {
            let box = glyphs[index].typographicBounds.rect
            guard box.width > 1 else { continue }
            let turn = time * 0.5 + Self.random(index, 90) * 6.28, size = 11 + Self.random(index, 91) * 9
            let x = box.midX + cos(turn) * 6, y = box.midY + sin(turn * 1.3) * 3
            mist.addEllipse(in: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
        }
        var soft = context
        soft.opacity = 0.24 * (1 - clear)
        soft.addFilter(.blur(radius: 7))
        soft.fill(mist, with: .color(color))
    }

    private func drawGrains(_ glyphs: [Text.Layout.RunSlice], _ context: GraphicsContext) {
        var paths = Array(repeating: Path(), count: Self.levels)
        // 長い文でも重くならないように、粒の数に上限を付ける
        let each = max(1, min(34, 2000 / glyphs.count)), step = max(1, glyphs.count / 2000)
        for index in stride(from: 0, to: glyphs.count, by: step) {
            let box = glyphs[index].typographicBounds.rect, fog = 1 - progress(index, glyphs.count)
            guard box.width > 1, fog > 0.01 else { continue }
            for grain in 0..<each {
                let key = index * 64 + grain
                let phase = Self.random(key, 1) * 6.28, speed = 0.5 + Self.random(key, 2) * 1.1
                let reach = (3 + Self.random(key, 3) * 7) * (0.35 + 0.65 * fog)
                let x = box.minX + Self.random(key, 4) * box.width + sin(time * speed + phase) * reach
                let y = box.minY + (0.12 + Self.random(key, 5) * 0.8) * box.height + cos(time * speed * 0.8 + phase * 2) * reach * 0.5
                let size = 0.55 + Self.random(key, 6) * 0.75
                let glow = 0.25 + 0.75 * abs(sin(time * (0.6 + speed) + phase * 3))
                let level = min(Self.levels - 1, Int(glow * fog * Double(Self.levels)))
                paths[level].addEllipse(in: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
            }
        }
        for (level, path) in paths.enumerated() {
            context.fill(path, with: .color(color.opacity(0.75 * Double(level + 1) / Double(Self.levels))))
        }
    }

    /// 同じ粒には、いつも同じ数を返す。0から1
    private static func random(_ key: Int, _ salt: Int) -> Double {
        var value = UInt64(truncatingIfNeeded: key &* 131 &+ salt) &+ 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Double(value >> 11) / Double(1 << 53)
    }
}
