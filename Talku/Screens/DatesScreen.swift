import SwiftUI

/// 日付だけを扱う計算。2027-01-01 の形の文字と行き来する
enum Days {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
    static var today: Date { calendar.startOfDay(for: Date()) }

    static func date(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func text(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func between(_ from: Date, _ to: Date) -> Int { calendar.dateComponents([.day], from: from, to: to).day ?? 0 }

    /// 次に来る日。もう来ないなら nil。うるう日は、ない年には2月28日にする
    static func next(_ item: Anniversary, after today: Date = Days.today) -> Date? {
        guard let day = date(item.day) else { return nil }
        if day >= today { return day }
        guard item.yearly else { return nil }
        let passed = calendar.dateComponents([.year], from: day, to: today).year ?? 0
        return [passed, passed + 1].lazy.compactMap { calendar.date(byAdding: .year, value: $0, to: day) }.first { $0 >= today }
    }

    /// 付き合ってから end までの節目。1ヶ月ごと、1年ごと、100日ごと
    static func milestones(from start: Date, until end: Date) -> [(title: String, day: Date)] {
        guard end > start else { return [] }
        let days = stride(from: 100, through: between(start, end) + 1, by: 100).compactMap { number in
            calendar.date(byAdding: .day, value: number - 1, to: start).map { (title: "\(number)日目", day: $0) }
        }
        let months = (1...(calendar.dateComponents([.month], from: start, to: end).month ?? 0) + 1).compactMap { number in
            calendar.date(byAdding: .month, value: number, to: start).map { (title: number % 12 == 0 ? "\(number / 12)周年" : span(number), day: $0) }
        }
        return (days + months).filter { $0.day <= end }.sorted { $0.day < $1.day }
    }

    /// これから来る節目を近い順に4つ。次の周年は、先でも必ず入れる
    static func coming(from start: Date, after today: Date = Days.today) -> [(title: String, day: Date)] {
        let end = calendar.date(byAdding: .month, value: 13, to: max(start, today)) ?? today
        let all = milestones(from: start, until: end).filter { $0.day >= today }, near = Array(all.prefix(4))
        guard !near.contains(where: { $0.title.hasSuffix("周年") }), let year = all.first(where: { $0.title.hasSuffix("周年") }) else { return near }
        return near + [year]
    }

    /// 1年2ヶ月、のような長さ
    static func span(_ months: Int) -> String {
        (months >= 12 ? "\(months / 12)年" : "") + (months % 12 > 0 ? "\(months % 12)ヶ月" : "")
    }

    /// 付き合ってからの長さ。1ヶ月に満たなければ nil
    static func passed(from start: Date, to today: Date = Days.today) -> String? {
        let parts = calendar.dateComponents([.month, .day], from: start, to: today)
        guard let months = parts.month, months > 0 else { return nil }
        return span(months) + (parts.day.map { $0 > 0 ? "と\($0)日" : "" } ?? "")
    }

    static func left(_ date: Date) -> String {
        let days = between(today, date)
        return days == 0 ? "今日" : days > 0 ? "あと\(days)日" : "\(-days)日前"
    }
}

struct DatesScreen: View {
    private let store = Store.shared
    @Environment(\.dismiss) private var dismiss
    @State private var editor: Editor?
    @State private var deleting: Anniversary?
    /// 払いきって、端まで動いて消えている行。確認をやめたら戻す
    @State private var awayID: String?

    private enum Editor: Identifiable {
        case start, new, edit(Anniversary)

        var id: String {
            switch self {
            case .start: "start"
            case .new: "new"
            case .edit(let item): "edit \(item.id)"
            }
        }
    }

    private var start: Anniversary? { store.dates.first { $0.id == Anniversary.startID } }

    /// 次に来る日が近い順。もう過ぎたものは後ろへ
    private var items: [(item: Anniversary, next: Date?)] {
        store.dates.filter { $0.id != Anniversary.startID && $0.id != awayID }.map { ($0, Days.next($0)) }
            .sorted { ($0.next ?? .distantFuture, $1.item.day) < ($1.next ?? .distantFuture, $0.item.day) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section { counter }.listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                if let start, let day = Days.date(start.day) {
                    Section {
                        ForEach(Days.coming(from: day), id: \.title) { MilestoneRow(title: $0.title, day: $0.day, note: $0.day.dayOnlyLabel) }
                        NavigationLink { MilestonesScreen(start: day) } label: { Text("もっと見る").font(.ui(.body, .medium)).foregroundStyle(Color.brand) }
                    }
                }
                if !items.isEmpty {
                    Section {
                        ForEach(items, id: \.item.id) { row($0.item, next: $0.next) }
                    }
                }
            }
            .formLook()
            .animation(.default, value: items.map(\.item.id))
            .navigationTitle("記念日")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CloseButton { dismiss() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editor = .new } label: { Label("追加", image: "q-plus") }
                }
            }
        }
        .tint(Color.primary)
        .sheet(item: $editor) { editor in
            switch editor {
            case .start: DateEditor(item: start, isStart: true)
            case .new: DateEditor(item: nil)
            case .edit(let item): DateEditor(item: item)
            }
        }
        .alert("「\(deleting?.name ?? "")」を削除しますか？", isPresented: $deleting.isPresent(), presenting: deleting) { item in
            Button("削除", role: .destructive) { store.delete(item) }
            Button("キャンセル", role: .cancel) {}
        }
        .onChange(of: deleting) {
            guard deleting == nil, awayID != nil else { return }
            Task {
                // 削除が先に反映されるのを待つ。やめたときだけ、行が戻って見える
                try? await Task.sleep(for: .milliseconds(80))
                withAnimation { awayID = nil }
            }
        }
    }

    private var counter: some View {
        Button { editor = .start } label: {
            VStack(spacing: 8) {
                HStack(spacing: -10) {
                    Face(person: store.me, size: 62)
                    Face(person: store.partner, size: 62).overlay { Circle().strokeBorder(Color.group, lineWidth: 3) }
                }
                if let start, let day = Days.date(start.day) {
                    let count = Days.between(day, Days.today)
                    if count >= 0 {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(count + 1)").font(.ui(size: 58, .bold).monospacedDigit()).foregroundStyle(Color.brand)
                            Text("日目").font(.ui(.title3, .semibold))
                        }
                        if let passed = Days.passed(from: day) { Text(passed).font(.ui(.headline)) }
                    } else {
                        Text(Days.left(day)).font(.ui(size: 40, .bold)).foregroundStyle(Color.brand)
                    }
                    Text(day.formatted(.dateTime.year().month().day().locale(Locale(identifier: "ja_JP")))).font(.ui(.subheadline)).foregroundStyle(.secondary)
                } else {
                    Text("付き合った日を追加").font(.ui(.headline)).foregroundStyle(Color.brand).padding(.vertical, 12)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("start-day")
    }

    private func row(_ item: Anniversary, next: Date?) -> some View {
        Button { editor = .edit(item) } label: {
            HStack(spacing: 14) {
                RoomIcon(icon: item.icon, tint: item.color, size: 44)
                Text(item.name).font(.ui(.body, .medium)).lineLimit(2)
                Spacer()
                if let day = next ?? Days.date(item.day) { DayCount(day: day, note: day.dayOnlyLabel) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                awayID = item.id
                deleting = item
            } label: { Label("削除", image: "q-trash-fill") }
            .tint(.red)
            Button { editor = .edit(item) } label: { Label("編集", image: "q-pencil-fill") }.tint(.orange)
        }
        .contextMenu {
            Button { editor = .edit(item) } label: { Label("編集", image: "q-pencil") }
            Section { Button(role: .destructive) { deleting = item } label: { Label("削除", image: "q-trash") }.tint(.red) }
        }
    }
}

/// 「あと3日」と、その日付
private struct DayCount: View {
    let day: Date
    let note: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(Days.left(day)).font(.ui(.headline).monospacedDigit()).foregroundStyle(day == Days.today ? Color.brand : day < Days.today ? .secondary : .primary)
            Text(note).font(.ui(.caption)).foregroundStyle(.secondary)
        }
    }
}

private struct MilestoneRow: View {
    let title: String
    let day: Date
    let note: String

    var body: some View {
        HStack {
            Text(title).font(.ui(.body, .medium)).foregroundStyle(day < Days.today ? .secondary : .primary)
            Spacer()
            DayCount(day: day, note: note)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 節目の一覧。過ぎたものも並べて、次に来るものから見せる
private struct MilestonesScreen: View {
    let start: Date
    /// 何年先まで並べるか。下まで送ると増える
    @State private var years = 5

    var body: some View {
        let end = Days.calendar.date(byAdding: .year, value: years, to: max(start, Days.today)) ?? start
        let all = Days.milestones(from: start, until: end)
        ScrollViewReader { proxy in
            List {
                ForEach(all, id: \.title) { item in
                    MilestoneRow(title: item.title, day: item.day, note: item.day.fullDayLabel)
                        .onAppear { if item.title == all.last?.title, years < 100 { years += 5 } }
                }
            }
            .formLook()
            .onAppear { if let next = all.first(where: { $0.day >= Days.today }) { proxy.scrollTo(next.title, anchor: .top) } }
        }
        .navigationTitle("記念日")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DateEditor: View {
    let item: Anniversary?
    var isStart = false

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var icon: String
    @State private var tint: Tint
    @State private var day: Date
    @State private var isYearly: Bool
    @State private var search = ""

    init(item: Anniversary?, isStart: Bool = false) {
        self.item = item
        self.isStart = isStart
        _name = State(initialValue: item?.name ?? "")
        _icon = State(initialValue: item?.icon ?? "calendar-heart")
        _tint = State(initialValue: item?.color ?? .rose)
        _day = State(initialValue: item.flatMap { Days.date($0.day) } ?? Days.today)
        _isYearly = State(initialValue: item?.yearly ?? true)
    }

    private var cleanName: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }

    var body: some View {
        NavigationStack {
            Form {
                if isStart {
                    DatePicker("付き合った日", selection: $day, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().listRowBackground(Color.clear)
                } else {
                    Section {
                        HStack(spacing: 14) {
                            RoomIcon(icon: icon, tint: tint, size: 52)
                            TextField("記念日の名前", text: $name).font(.ui(.title3, .semibold))
                        }
                        DatePicker("日付", selection: $day, displayedComponents: .date)
                        Toggle("毎年", isOn: $isYearly)
                    }
                    Section("カラー") { TintGrid(selection: $tint) }
                    Section("アイコン") { IconSearchGrid(search: $search, tint: tint, selection: $icon) }
                }
            }
            .formLook()
            .tint(Color.brand)
            .navigationTitle(isStart ? "付き合った日" : item == nil ? "記念日を追加" : "編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CloseButton { dismiss() }
                ToolbarItem(placement: .topBarTrailing) { ConfirmButton(title: "保存", action: save).disabled(!isStart && cleanName.isEmpty) }
            }
        }
        .tint(Color.primary)
        .presentationDetents(isStart ? [.height(480), .large] : [.large])
    }

    private func save() {
        Store.shared.save(isStart
            ? Anniversary(id: Anniversary.startID, name: "付き合った日", icon: "heart", tint: Tint.rose.rawValue, day: Days.text(day), yearly: true)
            : Anniversary(id: item?.id ?? UUID().uuidString, name: cleanName, icon: icon, tint: tint.rawValue, day: Days.text(day), yearly: isYearly))
        dismiss()
    }
}
