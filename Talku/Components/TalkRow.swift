import SwiftUI

/// トークの1行。まとめて送った写真は、1行に集める
struct TalkRow: Identifiable, Equatable {
    var lines: [Line]
    /// 日付の区切り。同じ日の続きなら nil
    var day: String?
    /// この行の日付。上に貼り付けて出す
    var date: String?
    var gap: CGFloat = 0
    var isMine = false
    /// 続けて送ったうちの、いちばん下
    var isLast = true
    /// 吹き出しが上や下に続くとき、そちらの角を小さくしてつなげる
    var joinsTop = false
    var joinsBottom = false
    var isRead = false
    /// 吹き出しの横に出す時刻。続きの途中では出さない
    var time: String?
    /// 返信している相手のメッセージ
    var quote: Quote?
    /// 返信のつながりがあるもの
    var trees: Set<String> = []
    var unsendable: Set<String> = []

    struct Quote: Equatable {
        let id: String?
        var author: String?
        let name: String
        let text: String
    }

    var id: String { lines[0].rowID }
    var last: Line { lines[lines.count - 1] }

    @MainActor static func make(_ lines: [Line], in room: String) -> [TalkRow] {
        let store = Store.shared, calendar = Calendar.current
        let known = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let replied = Set(lines.compactMap(\.replyID))
        let partnerLast = lines.last { $0.authorID != store.myID }?.seq ?? 0
        let partnerRead = store.partnerReads[room] ?? 0

        var rows: [TalkRow] = [], places: [String: Int] = [:]
        for line in lines {
            // 送っているあいだに相手のメッセージがはさまっても、写真は1か所に集める
            if let place = places[line.rowID] {
                rows[place].lines.append(line)
            } else {
                places[line.rowID] = rows.count
                rows.append(TalkRow(lines: [line]))
            }
        }

        func isTogether(_ a: Line, _ b: Line) -> Bool {
            guard a.authorID == b.authorID, a.isScheduled == b.isScheduled else { return false }
            if a.isScheduled { return true }
            // 1分半以上空いたら、そこでひと区切り
            if b.sentAt.timeIntervalSince(a.sentAt) >= 90 { return false }
            return calendar.isDate(a.sentAt, inSameDayAs: b.sentAt)
        }
        func isRead(_ line: Line) -> Bool { line.authorID == store.myID && line.isSent && line.seq <= partnerRead }

        var date: String?
        for index in rows.indices {
            let first = rows[index].lines[0], last = rows[index].last
            let previous = index > 0 ? rows[index - 1].last : nil, next = index + 1 < rows.count ? rows[index + 1].lines[0] : nil
            let isNewDay = !first.isScheduled && (previous.map { !calendar.isDate($0.sentAt, inSameDayAs: first.sentAt) } ?? true)
            let isMine = last.authorID == store.myID, time = last.sentAt.timeLabel
            rows[index].isMine = isMine
            rows[index].day = isNewDay ? first.sentAt.dayLabel : nil
            date = rows[index].day ?? date
            rows[index].date = date
            let follows = previous.map { isTogether($0, first) } == true
            rows[index].gap = isNewDay || follows ? 3 : previous?.authorID == first.authorID && previous?.isScheduled == first.isScheduled ? 9 : 14
            rows[index].isLast = next.map { !isTogether(last, $0) } ?? true
            rows[index].joinsTop = follows && previous.map(BubbleView.holds) == true
            rows[index].joinsBottom = !rows[index].isLast && next.map(BubbleView.holds) == true
            rows[index].isRead = isRead(last)
            // 同じ時刻が続くあいだは、最後にだけ出す。既読の境目では、途中でも出す
            let isHidden = !rows[index].isLast && next.map { $0.sentAt.timeLabel == time && (!$0.isSent || !isMine || isRead($0) == isRead(last)) } ?? false
            rows[index].time = isHidden ? nil : time
            rows[index].quote = rows[index].lines.first { $0.replyID != nil }.flatMap { line in
                guard let id = line.replyID else { return nil }
                guard let target = known[id] ?? store.message(id).map(Line.init) else { return Quote(id: nil, name: "返信", text: "消えたメッセージ") }
                return Quote(id: id, author: target.authorID, name: store.people[target.authorID]?.name ?? "", text: target.summary)
            }
            rows[index].trees = Set(rows[index].lines.filter { $0.replyID != nil || replied.contains($0.id) }.map(\.id))
            rows[index].unsendable = Set(rows[index].lines.filter { line in
                isMine && Date().timeIntervalSince(line.sentAt) < 24 * 60 * 60 && line.seq > partnerLast && line.laterBy == nil
                    && line.reactions.keys.allSatisfy { $0 == store.myID }
            }.map(\.id))
        }
        return rows
    }
}

/// 日付の区切りと、1行分の吹き出し
struct TalkRowView: View {
    let row: TalkRow
    let talk: Talk
    /// 日付を貼り付ける所。なければ、日付はほかの行と一緒に流れる
    var pin: DayPin?
    @State private var isPast = false

    var body: some View {
        if let pin {
            let hasDay = row.day != nil, line = pin.line, tail = DayPin.tail
            content
                .onGeometryChange(for: DayPin.Place.self) { DayPin.place($0.frame(in: .global), hasDay: hasDay, line: line, tail: tail) } action: { place in
                    pin.update(row.id, row.date, place)
                    if isPast != place.isPast { isPast = place.isPast }
                }
                .onDisappear { pin.update(row.id, nil, DayPin.Place()) }
        } else {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if let day = row.day {
                Text(day)
                    .font(.ui(.caption, .medium))
                    .foregroundStyle(.secondary)
                    // 貼り付いているあいだは、上の日付に任せる
                    .opacity(isPast ? 0 : 1)
                    .padding(.top, DayPin.lead)
                    .padding(.bottom, 10)
            }
            MessageRow(row: row, talk: talk).padding(.top, row.gap)
        }
    }
}
