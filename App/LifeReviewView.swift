import SwiftUI
import ShadowCore

// MARK: - weekly review

struct LifeReviewView: View {
    let store: LifeStore
    let open: (LifeBook) -> Void
    @State private var moving: LifeCarry.Entry?
    @State private var priority = ""
    @State private var note = ""
    /// as last saved or read
    @State private var kept = ""
    /// another week than the one that is asked
    @State private var chosen: String?

    /// the first day of the week shown
    private var first: String {
        chosen ?? LifeReview.week(today: LifeDates.today, settings: store.settings) ?? LifeDate.week(of: LifeDates.today, first: store.settings.firstWeekday)[0]
    }

    /// what was written about the week goes into its record
    private func keep(_ week: String) {
        guard note != kept else { return }
        kept = note
        store.editWeek(week) { $0.note = note }
    }

    private func go(_ weeks: Int) { let next = LifeDate.add(7 * weeks, to: first); keep(first); chosen = next }

    var body: some View {
        let today = LifeDates.today, s = store.settings, first = self.first
        let r = LifeReview(week: first, records: Array(store.records.values), calendar: store.calendar, goals: store.goals, today: today, items: { store.items($0) })
        let week = r.days
        // today's tasks are still being done: only the days before are looked back on as left
        let left = r.open.filter { $0.date < today }
        ScrollView {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Weekly Review").font(.system(size: 22, weight: .semibold))
                        Spacer(minLength: 0)
                        LifeIconButton("chevron.left", "Week before") { go(-1) }
                        LifeIconButton("chevron.right", "Week after") { go(1) }.disabled(week[6] >= today).opacity(week[6] >= today ? 0.3 : 1)
                    }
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
                if !r.dropped.isEmpty {
                    LifeCard(title: "Taken off", note: "\(r.dropped.count)") {
                        ForEach(r.dropped, id: \.task.id) { Label($0.task.title, systemImage: "minus.circle").font(.system(size: 14)) }
                    }
                }
                habits(week)
                LifeCard(title: "Planned time", note: LifeDates.span(r.minutes.values.reduce(0, +))) {
                    CategoryTotals(totals: LifePlan.sorted(r.minutes), settings: s)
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
                LifeCard(title: "Notes of the week") {
                    TextField("How was it? What did you learn?", text: $note, axis: .vertical).lineLimit(3...12).font(.system(size: 15))
                        .accessibilityIdentifier("weekNote")
                }
                if store.weeks[first]?.done == true {
                    Label("Reviewed", systemImage: "checkmark.seal").font(.system(size: 14)).foregroundStyle(Theme.mute)
                } else {
                    Button { store.editWeek(first) { $0.note = note; $0.finish(today: today) }; kept = note } label: {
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
        .onChange(of: first, initial: true) { _, w in kept = store.weeks[w]?.note ?? ""; note = kept }
        // written on another device while nothing was changed here
        .onChange(of: store.weeks[first]?.note ?? "") { _, n in if note == kept { kept = n; note = n } }
        // saved when you stop for a moment, and when the page goes away
        .task(id: note) {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { keep(first) }
        }
        .onDisappear { keep(first) }
        .sheet(item: $moving) { e in DaySheet(title: "Move to a day", date: LifeDate.add(1, to: today)) { store.bring(e.task.id, from: e.date, to: $0) } }
    }

    private func empty(_ s: String) -> some View { Text(s).font(.system(size: 14)).foregroundStyle(Theme.mute) }

    private func habits(_ week: [String]) -> some View {
        let all = store.habits.map { (habit: $0, stats: store.stats($0, week)) }.filter { $0.stats.expected > 0 }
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
            ForEach(store.records[day]?.tasks.filter { $0.shown && $0.list == .main } ?? []) { Label($0.title, systemImage: "star").font(.system(size: 14)) }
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
                Button(role: .destructive) { store.remove(entry.task.id, from: entry.date) } label: { Label("Delete", systemImage: "trash") }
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
    case now, weather, tasks, habits, plan, upcoming, goals, journal, review
    var id: String { rawValue }
    var title: String {
        switch self {
        case .now: return "Prayer times"
        case .weather: return "Weather"
        case .tasks: return "Today's main tasks"
        case .upcoming: return "Events and reminders"
        case .habits: return "Today's habits"
        case .plan: return "Planned time"
        case .goals: return "Active goals"
        case .journal: return "Journal"
        case .review: return "Weekly review, when it is time"
        }
    }
    static func shown(_ s: LifeSettings) -> [LifeWidget] {
        var out: [LifeWidget] = []
        for w in s.dash.compactMap(LifeWidget.init(rawValue:)) where !out.contains(w) { out.append(w) }
        return out
    }
}

struct LifeDashboard: View {
    let store: LifeStore
    let open: (LifeBook) -> Void
    let openDay: (String) -> Void
    @Environment(LibraryModel.self) private var model
    @State private var event: LifeEvent?

    var body: some View {
        TimelineView(.everyMinute) { context in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    top(context.date)
                    ForEach(LifeWidget.shown(store.settings)) { w in
                        switch w {
                        case .now: prayers(context.date)
                        case .weather: if store.settings.weather { LifeCard(title: w.title, note: store.settings.city) { WeatherStrip(settings: store.settings) } }
                        case .tasks: tasks
                        case .upcoming: events
                        case .habits: LifeCard(title: w.title) { HabitsToday(store: store, date: LifeDates.today) }
                        case .plan: planned
                        case .goals: goals
                        case .journal: journal
                        case .review:
                            if store.reviewDue != nil {
                                LifeCard(title: "Your weekly review is ready") {
                                    Button("Open Weekly Review") { open(.review) }.font(.system(size: 14, weight: .semibold))
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            // a new day while the app was open
            .onChange(of: LifeDates.today) { _, _ in store.reload() }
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
        let times = LifeDates.prayers(LifeDates.key(now), store.settings), minute = LifeDates.minute(now)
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
        let list = store.items(store.today).filter { $0.habit == nil && $0.list == .main }, carried = store.carried.count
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
        let plan = store.plan(store.today, store.items(store.today))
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
        let today = LifeDates.today, there = model.item(LifeJournal.page(today)).map { !$0.deleted } ?? false
        return LifeCard(title: "Journal") {
            if !there { Text("No page for today yet.").font(.system(size: 14)).foregroundStyle(Theme.mute) }
            Button(there ? "Open today's entry" : "Write about today") { openDay(today) }.font(.system(size: 14, weight: .semibold))
        }
    }
}
