import SwiftUI
import ShadowCore

// MARK: - weekly review

struct LifeReviewView: View {
    let store: LifeStore
    let open: (LifeBook) -> Void
    @State private var moving: LifeCarry.Entry?
    @State private var priority = ""

    var body: some View {
        let today = LifeDates.today, s = store.settings
        let week = LifeReview.week(today: today, settings: s)
        let r = LifeReview(days: week, records: Array(store.records.values), settings: s, calendar: store.calendar, goals: store.goals, today: today)
        // today's tasks are still being done: only the days before are looked back on as left
        let left = r.open.filter { $0.date < today }
        ScrollView {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Weekly Review").font(.system(size: 22, weight: .semibold))
                    Text(LifeDates.title(week[0]) + " – " + LifeDates.title(week[6])).font(.system(size: 14)).foregroundStyle(Theme.mute)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                LifeCard(title: "Still open", note: "\(left.count)") {
                    if left.isEmpty { empty("Nothing is left from this week.") }
                    ForEach(left, id: \.task.id) { LeftTask(store: store, entry: $0, choose: { moving = $0 }) }
                }
                LifeCard(title: "Done", note: "\(r.done.count)") {
                    if r.done.isEmpty { empty("No finished tasks.") }
                    ForEach(r.done, id: \.task.id) { Label($0.task.title, systemImage: "checkmark.circle.fill").font(.system(size: 14)) }
                }
                if !r.carried.isEmpty {
                    LifeCard(title: "Moved to another day", note: "\(r.carried.count)") {
                        ForEach(r.carried, id: \.task.id) { Label($0.task.title, systemImage: "arrow.right").font(.system(size: 14)) }
                    }
                }
                habits(week, today)
                LifeCard(title: "Planned time", note: LifeDates.span(r.minutes.values.reduce(0, +))) {
                    CategoryTotals(totals: r.minutes.map { (id: $0.key, minutes: $0.value) }.sorted { ($0.minutes, $1.id) > ($1.minutes, $0.id) }, settings: s)
                }
                LifeCard(title: "Goals", note: r.milestones.isEmpty ? "" : "\(r.milestones.count) milestones reached") {
                    ForEach(r.milestones, id: \.self) { Label($0, systemImage: "flag.checkered").font(.system(size: 14)) }
                    let active = store.goals.goals.filter { $0.status == .active }
                    if active.isEmpty && r.milestones.isEmpty { empty("No active goals.") }
                    ForEach(active) { GoalLine(goal: $0) }
                    Button("Open Goals") { open(.goals) }.font(.system(size: 14, weight: .semibold))
                }
                LifeCard(title: "Events this week", note: "\(r.events.count)") {
                    if r.events.isEmpty { empty("None.") }
                    ForEach(r.events) { Label("\($0.title) · \(LifeDates.title($0.date))", systemImage: $0.status == .done ? "checkmark.circle.fill" : "calendar").font(.system(size: 14)) }
                }
                next(r, today)
                if s.reviewed == week[0] {
                    Label("Reviewed", systemImage: "checkmark.seal").font(.system(size: 14)).foregroundStyle(Theme.mute)
                } else {
                    Button { var x = s; x.reviewed = week[0]; store.save(x) } label: {
                        Text("Finish the review").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity, minHeight: 46).background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .sheet(item: $moving) { e in DaySheet(title: "Move to a day", date: LifeDate.add(1, to: today)) { store.bring(e.task.id, from: e.date, to: $0) } }
    }

    private func empty(_ s: String) -> some View { Text(s).font(.system(size: 14)).foregroundStyle(Theme.mute) }

    private func habits(_ week: [String], _ today: String) -> some View {
        let all = store.habits.map { h in
            (habit: h, stats: LifeHabitStats.of(h, counts: store.counts[h.id] ?? [:], days: week, today: today, firstWeekday: store.settings.firstWeekday))
        }.filter { $0.stats.expected > 0 }
        return LifeCard(title: "Habits") {
            if all.isEmpty { empty("Nothing was asked of you this week.") }
            ForEach(all, id: \.habit.id) { row in
                HStack {
                    Text(row.habit.name).font(.system(size: 14))
                    Spacer()
                    Text("\(row.stats.done) done" + (row.stats.missed > 0 ? " · \(row.stats.missed) missed" : "")).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.mute)
                }
            }
            Button("Open Habit Tracker") { open(.habits) }.font(.system(size: 14, weight: .semibold))
        }
    }

    private func next(_ r: LifeReview, _ today: String) -> some View {
        // the first day after this week (or today, when looking back)
        let day = max(LifeDate.add(1, to: r.days[6]), today)
        return LifeCard(title: "Next week") {
            ForEach(r.upcoming) { Label("\($0.title) · \(LifeDates.title($0.date))", systemImage: "calendar").font(.system(size: 14)) }
            Text("What matters most? It goes to the main tasks of \(LifeDates.title(day)).").font(.system(size: 13)).foregroundStyle(Theme.mute)
            ForEach(store.records[day]?.open(.main) ?? []) { Label($0.title, systemImage: "star").font(.system(size: 14)) }
            HStack {
                TextField("Add a priority…", text: $priority).onSubmit { add(day) }
                Button { add(day) } label: { Image(systemName: "plus.circle.fill").font(.system(size: 22)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent).accessibilityLabel("Add the priority")
            }
            .padding(.horizontal, 10).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.chip))
        }
    }

    private func add(_ day: String) {
        let t = priority.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        priority = ""
        store.addTask(LifeTask(title: t, list: .main), on: day)
    }
}

extension LifeCarry.Entry: Identifiable { public var id: String { date + task.id } }

/// A task left from an earlier day, and where it can go.
struct LeftTask: View {
    let store: LifeStore
    let entry: LifeCarry.Entry
    let choose: (LifeCarry.Entry) -> Void
    var body: some View {
        let today = LifeDates.today
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.task.title).font(.system(size: 15))
                Text("from " + LifeDates.title(entry.date)).font(.system(size: 12)).foregroundStyle(Theme.mute)
            }
            Spacer(minLength: 0)
            Button("Today") { move(today) }.font(.system(size: 14, weight: .semibold))
            Menu {
                Button("Move to tomorrow") { move(LifeDate.add(1, to: today)) }
                Button("Move to next week") { move(LifeDate.add(7, to: today)) }
                Button("Choose a day…") { choose(entry) }
                Button(role: .destructive) { store.drop(entry.task.id, from: entry.date) } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.mute).frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(entry.task.title)")
        }
    }
    private func move(_ day: String) { store.bring(entry.task.id, from: entry.date, to: day) }
}

struct GoalLine: View {
    let goal: LifeGoal
    var body: some View {
        HStack(spacing: 8) {
            Text(goal.title).font(.system(size: 14)).lineLimit(1)
            Spacer(minLength: 0)
            if let p = goal.progress {
                LifeBar(part: p, color: Theme.accent).frame(width: 90)
                Text("\(Int((p * 100).rounded()))%").font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.mute).frame(width: 40, alignment: .trailing)
            } else {
                Text(goal.status.rawValue.capitalized).font(.system(size: 12)).foregroundStyle(Theme.mute)
            }
        }
    }
}

// MARK: - dashboard

/// The dashboard's parts, in the order they start with.
enum LifeWidget: String, CaseIterable, Identifiable {
    case prayers, weather, tasks, events, habits, planned, goals, journal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .prayers: return "Prayer times"
        case .weather: return "Weather"
        case .tasks: return "Today's main tasks"
        case .events: return "Events and reminders"
        case .habits: return "Today's habits"
        case .planned: return "Planned time"
        case .goals: return "Active goals"
        case .journal: return "Journal"
        }
    }
    static func shown(_ s: LifeSettings) -> [LifeWidget] { s.widgets.map { $0.compactMap(LifeWidget.init(rawValue:)) } ?? allCases }
}

struct LifeDashboard: View {
    let store: LifeStore
    let open: (LifeBook) -> Void
    @State private var event: LifeEvent?

    var body: some View {
        TimelineView(.everyMinute) { context in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    top(context.date)
                    if LifeReview.isDue(today: LifeDates.today, settings: store.settings) {
                        LifeCard(title: "Your weekly review is ready") {
                            Button("Open Weekly Review") { open(.review) }.font(.system(size: 14, weight: .semibold))
                        }
                    }
                    ForEach(LifeWidget.shown(store.settings)) { w in
                        switch w {
                        case .prayers: prayers(context.date)
                        case .weather: if store.settings.weatherOff != true { LifeCard(title: w.title, note: store.settings.city) { WeatherStrip(settings: store.settings) } }
                        case .tasks: tasks
                        case .events: events
                        case .habits: LifeCard(title: w.title) { HabitsToday(store: store, date: LifeDates.today) }
                        case .planned: planned
                        case .goals: goals
                        case .journal: journal
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            // a new day while the app was open
            .onChange(of: LifeDates.key(context.date)) { _, _ in store.reload() }
            .onChange(of: context.date) { _, _ in LifeWeather.shared.refresh(store.settings) }
        }
        .sheet(item: $event) { e in EventSheet(store: store, event: e, isNew: false) }
    }

    private func top(_ now: Date) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(now.formatted(date: .omitted, time: .shortened)).font(.system(size: 34, weight: .semibold))
                Text(LifeDates.title(LifeDates.today)).font(.system(size: 16)).foregroundStyle(Theme.mute)
            }
            Spacer(minLength: 0)
            if let r = LifeWeather.shared.current(store.settings) {
                let look = LifeWeather.look(r.code)
                VStack(alignment: .trailing, spacing: 2) {
                    Label("\(Int(r.now.rounded()))°", systemImage: look.symbol).font(.system(size: 26, weight: .medium))
                    Text(look.name).font(.system(size: 14)).foregroundStyle(Theme.mute)
                }
            }
        }
    }

    private func prayers(_ now: Date) -> some View {
        let times = LifeDates.prayers(LifeDates.today, store.settings)
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let next = times.firstIndex { $0 > minute }
        return LifeCard(title: "Prayer times", note: store.settings.city) {
            HStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { i in
                    VStack(spacing: 3) {
                        Text(LifeDates.periods[i]).font(.system(size: 13, weight: next == i ? .bold : .regular))
                        Text(LifeDates.clock(times[i])).font(.system(size: 13).monospacedDigit())
                    }
                    .foregroundStyle(next == i ? Theme.accent : Theme.ink)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var tasks: some View {
        let list = store.today.open(.main), carried = store.carried.count
        return LifeCard(title: "Today's main tasks", note: carried == 0 ? "" : "\(carried) carried over") {
            if list.isEmpty { Text("Nothing yet.").font(.system(size: 14)).foregroundStyle(Theme.mute) }
            ForEach(list) { t in
                HStack(spacing: 6) {
                    CheckButton(done: t.done, name: t.title) { store.toggle(t, on: LifeDates.today) }
                    Text(t.title).font(.system(size: 15)).strikethrough(t.done)
                    Spacer(minLength: 0)
                }
            }
            Button("Open Daily Planner") { store.show(LifeDates.today); open(.planner) }.font(.system(size: 14, weight: .semibold))
        }
    }

    private var events: some View {
        let list = store.coming
        return LifeCard(title: "Events", note: list.count > 6 ? "\(list.count) coming" : "") {
            if list.isEmpty { Text("Nothing in the next two weeks.").font(.system(size: 14)).foregroundStyle(Theme.mute) }
            ForEach(list.prefix(6)) { e in EventRow(event: e, settings: store.settings, showDate: true) { event = e } }
            Button("Open Calendar") { open(.calendar) }.font(.system(size: 14, weight: .semibold))
        }
    }

    private var planned: some View {
        let plan = store.plan(of: store.today)
        return LifeCard(title: "Planned today", note: "\(LifeDates.span(plan.planned)) of \(LifeDates.span(plan.length))") {
            CategoryTotals(totals: plan.byCategory, settings: store.settings)
        }
    }

    private var goals: some View {
        let active = store.goals.goals.filter { $0.status == .active }
        return LifeCard(title: "Active goals") {
            if active.isEmpty { Text("No active goals.").font(.system(size: 14)).foregroundStyle(Theme.mute) }
            ForEach(active.prefix(6)) { GoalLine(goal: $0) }
            Button("Open Goals") { open(.goals) }.font(.system(size: 14, weight: .semibold))
        }
    }

    private var journal: some View {
        let e = store.entry(LifeDates.today)
        return LifeCard(title: "Journal") {
            Text(e.isEmpty ? "Nothing written today." : e.title.isEmpty ? e.text : e.title).font(.system(size: 14)).foregroundStyle(Theme.mute).lineLimit(2)
            Button(e.isEmpty ? "Write about today" : "Open today's entry") { open(.memories) }.font(.system(size: 14, weight: .semibold))
        }
    }
}
