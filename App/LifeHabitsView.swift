import SwiftUI
import UIKit
import ShadowCore

// MARK: - habit tracker

struct LifeHabitsView: View {
    let store: LifeStore
    @State private var month = LifeDate.month(LifeDates.today)
    @State private var editing: LifeHabit?
    @State private var isNew = false
    @State private var export: HabitExport?

    var body: some View {
        let today = LifeDates.today
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                LifeIconButton("chevron.left", "Month before") { month = LifeDate.addMonths(-1, to: month) }
                Text(monthTitle(month)).font(.system(size: 18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                LifeIconButton("chevron.right", "Month after") { month = LifeDate.addMonths(1, to: month) }
                    .disabled(month >= LifeDate.month(today)).opacity(month >= LifeDate.month(today) ? 0.3 : 1)
                Spacer(minLength: 0)
                LifeIconButton("square.and.arrow.up", "Export this month") { export = HabitExport.make(month: month, store: store) }
                    .disabled(store.habits.isEmpty)
                LifeIconButton("plus", "New habit") { isNew = true; editing = LifeHabit(name: "", start: today) }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(spacing: 12) {
                    if store.habits.isEmpty {
                        LifeCard(title: "No habits yet") {
                            Text("Press + to add one. It then shows in the Daily Planner on its days.").font(.system(size: 14)).foregroundStyle(Theme.mute)
                        }
                    }
                    if month == LifeDate.month(today), !store.habits.isEmpty {
                        lastMonth(today)
                        LifeCard(title: "Today") { HabitsToday(store: store, date: today) }
                    }
                    summary(today)
                    ForEach(store.habits) { card($0, today) }
                }
                .padding(12)
            }
        }
        .sheet(item: $editing) { h in HabitSheet(store: store, habit: h, isNew: isNew) }
        .sheet(item: $export) { e in
            NavigationStack {
                List {
                    ShareLink(item: e.pdf) { Label("PDF, to read or print", systemImage: "doc.richtext") }
                    ShareLink(item: e.csv) { Label("Table (CSV), for Excel or Numbers", systemImage: "tablecells") }
                }
                .navigationTitle("Habits · " + monthTitle(month))
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium])
        }
    }

    /// A new month starts empty; the last one is a press away for its first week.
    @ViewBuilder
    private func lastMonth(_ today: String) -> some View {
        let last = LifeDate.addMonths(-1, to: month)
        if (Int(today.suffix(2)) ?? 9) <= 7, store.counts.values.contains(where: { $0.keys.contains { $0.hasPrefix(last) } }) {
            LifeCard(title: "A new month") {
                Button("See and export the summary of " + monthTitle(last)) { month = last }.font(.system(size: 14, weight: .semibold))
            }
        }
    }

    private func stats(_ h: LifeHabit, _ days: [String], _ today: String) -> LifeHabitStats {
        LifeHabitStats.of(h, counts: store.counts[h.id] ?? [:], days: days, today: today, firstWeekday: store.settings.firstWeekday)
    }

    @ViewBuilder
    private func summary(_ today: String) -> some View {
        let days = LifeDate.days(ofMonth: month)
        let all = store.habits.map { (habit: $0, stats: stats($0, days, today)) }.filter { $0.stats.expected > 0 }
        if !all.isEmpty {
            let done = all.reduce(0) { $0 + $1.stats.done }, expected = all.reduce(0) { $0 + $1.stats.expected }
            LifeCard(title: "This month's progress", note: "\(done) of \(expected)") {
                ForEach(all, id: \.habit.id) { row in
                    HStack(spacing: 8) {
                        Text(row.habit.name).font(.system(size: 14)).lineLimit(1).frame(width: 120, alignment: .leading)
                        LifeBar(part: row.stats.rate ?? 0, color: Color(hex: row.habit.color) ?? Theme.accent)
                        Text("\(Int(((row.stats.rate ?? 0) * 100).rounded()))%").font(.system(size: 13).monospacedDigit()).frame(width: 46, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func card(_ h: LifeHabit, _ today: String) -> some View {
        let days = LifeDate.days(ofMonth: month)
        let first = store.settings.firstWeekday
        let s = stats(h, days, today)
        let streak = LifeHabitStats.streaks(h, counts: store.counts[h.id] ?? [:], from: LifeDate.addMonths(-12, to: LifeDate.month(today)) + "-01", today: today, firstWeekday: first)
        let week = stats(h, LifeDate.week(of: today, first: first), today)
        let unit = h.repeats == .perWeek ? "weeks" : "days"
        return LifeCard(title: h.name, note: h.paused ? "Paused" : scheduleText(h)) {
            if let c = store.settings.category(h.category) { CategoryMark(category: c) }
            if !h.notes.isEmpty { Text(h.notes).font(.system(size: 13)).foregroundStyle(Theme.mute) }
            grid(h, days, today)
            Text("Month \(s.done) of \(s.expected) · This week \(week.done) of \(week.expected) · In a row \(streak.now) \(unit) (best \(streak.best))")
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.mute)
            HStack(spacing: 16) {
                Button("Edit") { isNew = false; editing = h }
                Button(h.paused ? "Go on" : "Pause") { var x = h; x.setPaused(!h.paused, today: today); store.save(x) }
            }
            .font(.system(size: 13, weight: .semibold))
        }
    }

    /// The month's days: filled = done, ring = on its list, faint = not asked. A press changes a day that has come.
    private func grid(_ h: LifeHabit, _ days: [String], _ today: String) -> some View {
        let color = Color(hex: h.color) ?? Theme.accent
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 4)], spacing: 4) {
            ForEach(days, id: \.self) { d in
                let done = store.isDone(h, on: d), asked = h.scheduled(on: d)
                Button { store.setCount(h, on: d, done ? 0 : max(1, h.target)) } label: {
                    Text("\(Int(d.suffix(2)) ?? 0)").font(.system(size: 12, weight: d == today ? .bold : .regular).monospacedDigit())
                        .frame(width: 32, height: 32)
                        .foregroundStyle(done ? (Theme.isLight(color) ? Color.black : .white) : asked ? Theme.ink : Theme.mute)
                        .background { Circle().fill(done ? color : .clear) }
                        .overlay { if asked || done { Circle().strokeBorder(color.opacity(d > today ? 0.3 : 0.9), lineWidth: d == today ? 2.5 : 1) } }
                }
                .buttonStyle(.plain)
                .disabled(d > today)
                .accessibilityLabel("\(h.name), \(LifeDates.title(d)), \(done ? "done" : asked ? "not done" : "free")")
            }
        }
    }
}

func monthTitle(_ month: String) -> String { LifeDates.date(month + "-01").formatted(.dateTime.month(.wide).year()) }

func scheduleText(_ h: LifeHabit) -> String {
    switch h.repeats {
    case .daily: return "Every day"
    case .perWeek: return "\(h.every) days a week"
    case .everyDays: return "Every \(h.every) days"
    case .weekdays:
        // (4 January 2026 was a Sunday)
        return h.weekdays.sorted().map { LifeDates.date(LifeDate.add($0 - 1, to: "2026-01-04")).formatted(.dateTime.weekday(.abbreviated)) }.joined(separator: ", ")
    }
}

/// A plain bar: how much of it is filled.
struct LifeBar: View {
    let part: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(Theme.chip)
                RoundedRectangle(cornerRadius: 4).fill(color).frame(width: g.size.width * min(1, max(0, part)))
            }
        }
        .frame(height: 10)
    }
}

/// The habits of a day, with a check, or a count when it takes more than one.
struct HabitsToday: View {
    let store: LifeStore
    let date: String
    var body: some View {
        let due = store.due(on: date)
        if due.isEmpty { Text("No habits on this day.").font(.system(size: 14)).foregroundStyle(Theme.mute) }
        ForEach(due) { h in HabitRow(store: store, habit: h, date: date) }
    }
}

struct HabitRow: View {
    let store: LifeStore
    let habit: LifeHabit
    let date: String
    var body: some View {
        let n = store.count(habit, on: date), step = habit.unit == .minutes ? 5 : 1
        HStack(spacing: 6) {
            CheckButton(done: store.isDone(habit, on: date), name: habit.name) {
                store.setCount(habit, on: date, store.isDone(habit, on: date) ? 0 : max(1, habit.target))
            }
            Text(habit.name).font(.system(size: 15))
            Spacer(minLength: 0)
            if habit.target > 1 {
                Text("\(n) / \(habit.target)\(habit.unit == .minutes ? " min" : "")").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.mute)
                Stepper("Done for \(habit.name)", value: Binding(get: { n }, set: { store.setCount(habit, on: date, $0) }), in: 0...2000, step: step).labelsHidden()
            }
        }
    }
}

struct HabitSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: LifeStore
    @State var habit: LifeHabit
    let isNew: Bool
    @State private var asking = false

    private var ready: Bool {
        !habit.name.trimmingCharacters(in: .whitespaces).isEmpty && (habit.repeats != .weekdays || !habit.weekdays.isEmpty)
    }

    var body: some View {
        LifeForm(title: isNew ? "New habit" : "Habit", ready: ready, save: { store.save(habit) }) {
            Section {
                TextField("Name", text: $habit.name).accessibilityIdentifier("habitName")
                TextField("Notes", text: $habit.notes, axis: .vertical)
                CategoryPicker(categories: store.settings.categories, selection: $habit.category)
                Picker("Colour", selection: $habit.color) { ForEach(itemColors, id: \.hex) { Text($0.name).tag($0.hex) } }
                GoalPicker(goals: store.goals.goals, selection: $habit.goal)
            }
            Section("When") {
                Picker("Repeats", selection: $habit.repeats) {
                    Text("Every day").tag(LifeHabit.Repeat.daily)
                    Text("On chosen days").tag(LifeHabit.Repeat.weekdays)
                    Text("A number of days a week").tag(LifeHabit.Repeat.perWeek)
                    Text("Every few days").tag(LifeHabit.Repeat.everyDays)
                }
                switch habit.repeats {
                case .daily: EmptyView()
                case .weekdays:
                    HStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { i in
                            let d = (store.settings.firstWeekday - 1 + i) % 7 + 1
                            let on = habit.weekdays.contains(d)
                            Button {
                                if on { habit.weekdays.removeAll { $0 == d } } else { habit.weekdays.append(d) }
                            } label: {
                                Text(LifeDates.date(LifeDate.add(d - 1, to: "2026-01-04")).formatted(.dateTime.weekday(.abbreviated)))
                                    .font(.system(size: 13, weight: on ? .bold : .regular))
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(on ? Theme.accent : Theme.chip))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                case .perWeek: Stepper("\(habit.every) days a week", value: $habit.every, in: 1...7)
                case .everyDays: Stepper("Every \(habit.every) days", value: $habit.every, in: 2...60)
                }
                DatePicker("From", selection: lifeDate($habit.start), displayedComponents: .date)
                Toggle("Ends", isOn: Binding(get: { habit.end != nil }, set: { habit.end = $0 ? LifeDate.add(30, to: max(habit.start, LifeDates.today)) : nil }))
                if habit.end != nil {
                    DatePicker("Until", selection: lifeDate(Binding(get: { habit.end ?? habit.start }, set: { habit.end = $0 })), displayedComponents: .date)
                }
            }
            Section("How much makes a day complete") {
                Picker("Counted in", selection: $habit.unit) {
                    Text("Times").tag(LifeHabit.Unit.times)
                    Text("Minutes").tag(LifeHabit.Unit.minutes)
                }
                Stepper(habit.unit == .minutes ? "\(habit.target) min" : habit.target == 1 ? "Once" : "\(habit.target) times",
                        value: $habit.target, in: 1...600, step: 1)
                if habit.unit == .minutes {
                    HStack { ForEach([10, 20, 30, 45, 60], id: \.self) { m in Pill("\(m) min") { habit.target = m } } }
                }
            }
            if !isNew {
                Button("Delete habit", role: .destructive) { asking = true }
                    .confirmationDialog("Delete “\(habit.name)”? To stop for a while, use Pause.", isPresented: $asking, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { store.delete(habit); dismiss() }
                    }
            }
        }
        .onChange(of: habit.repeats) { _, r in if r == .perWeek { habit.every = min(7, habit.every) } else if r == .everyDays { habit.every = max(2, habit.every) } }
    }
}

// MARK: - a month to take out of the app

struct HabitExport: Identifiable {
    let id = UUID()
    let pdf: URL
    let csv: URL

    @MainActor
    static func make(month: String, store: LifeStore) -> HabitExport? {
        let days = LifeDate.days(ofMonth: month), today = LifeDates.today
        let rows = store.habits.map { h in
            (habit: h, counts: store.counts[h.id] ?? [:],
             stats: LifeHabitStats.of(h, counts: store.counts[h.id] ?? [:], days: days, today: today, firstWeekday: store.settings.firstWeekday))
        }
        func cell(_ s: String) -> String {
            // (a name that starts like a formula must stay a name in a spreadsheet)
            let t = s.first.map { "=+-@".contains($0) } == true ? "'" + s : s
            return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var csv = (["Habit", "Schedule", "Done", "Expected", "Percent"] + days).map(cell).joined(separator: ",") + "\r\n"
        for r in rows {
            let percent = r.stats.rate.map { "\(Int(($0 * 100).rounded()))" } ?? ""
            csv += ([cell(r.habit.name), cell(scheduleText(r.habit)), "\(r.stats.done)", "\(r.stats.expected)", percent] + days.map { r.counts[$0].map(String.init) ?? "" }).joined(separator: ",") + "\r\n"
        }
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let pdf = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            func write(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ bold: Bool = false, width: CGFloat = 300) {
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                (s as NSString).draw(in: CGRect(x: x, y: y, width: width, height: size * 1.5), withAttributes: [
                    .font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular), .foregroundColor: UIColor.black, .paragraphStyle: style])
            }
            var y: CGFloat = 1000
            for r in rows {
                if y > 740 {
                    ctx.beginPage()
                    write("Habits · " + monthTitle(month), 48, 44, 20, true, width: 500)
                    y = 92
                }
                let color = UIColor(Color(hex: r.habit.color) ?? .gray)
                write(r.habit.name, 48, y, 13, true)
                write("\(r.stats.done) of \(r.stats.expected)" + (r.stats.rate.map { " · \(Int(($0 * 100).rounded()))%" } ?? ""), 400, y, 12, width: 150)
                write(scheduleText(r.habit), 48, y + 18, 10)
                for (i, d) in days.enumerated() {
                    let box = CGRect(x: 48 + CGFloat(i) * 16, y: y + 38, width: 13, height: 13)
                    let path = UIBezierPath(ovalIn: box)
                    if (r.counts[d] ?? 0) >= max(1, r.habit.target) { color.setFill(); path.fill() }
                    UIColor.lightGray.setStroke(); path.lineWidth = 0.6; path.stroke()
                    write("\(i + 1)", box.minX + 1, y + 52, 7, width: 14)
                }
                y += 82
            }
        }
        let dir = FileManager.default.temporaryDirectory
        let a = dir.appendingPathComponent("SHIORI habits \(month).pdf"), b = dir.appendingPathComponent("SHIORI habits \(month).csv")
        do {
            try pdf.write(to: a)
            // (the mark at the start tells Excel the text is UTF-8: Arabic names)
            try (Data([0xEF, 0xBB, 0xBF]) + Data(csv.utf8)).write(to: b)
        } catch { return nil }
        return HabitExport(pdf: a, csv: b)
    }
}
