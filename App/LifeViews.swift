import SwiftUI
import ShadowCore

// MARK: - the books of the Life bag (second column)

struct LifeBooksColumn: View {
    let store: LifeStore
    let selected: LifeBook
    let open: (LifeBook) -> Void
    /// shown when this column is alone: back to the bags
    let back: (() -> Void)?
    @State private var settings = false

    var body: some View {
        VStack(spacing: Skin.gap) {
            HStack(spacing: 8) {
                if let back {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.headAccent).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show bags and books")
                }
                Text("Life").font(.system(size: 17, weight: .semibold))
                Spacer(minLength: 0)
                Button { settings = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.headAccent).frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Life settings")
            }
            .padding(.leading, back == nil ? 14 : 4).padding(.trailing, 6).frame(height: 58)
            .skinPanel(.head)
            PartLine()
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(LifeBook.allCases) { book in
                        let on = book == selected
                        Button { open(book) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: book.symbol).font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(on ? Theme.onSel : Theme.accent).frame(width: 26)
                                Text(book.title).font(.system(size: 15, weight: on ? .semibold : .regular)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(on ? Theme.onSel : Theme.ink)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(ChosenRow(on: on, radius: 9))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: .infinity)
            .skinPanel(.list)
        }
        .skinGap()
        .sheet(isPresented: $settings) { LifeSettingsSheet(store: store) }
    }
}

// MARK: - the open book

struct LifeView: View {
    let store: LifeStore
    let book: LifeBook
    let open: (LifeBook) -> Void
    /// the journal's page of a day
    let openDay: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if store.readOnly {
                Label("Your records are only shown for now. They can be changed once the server was reached, so nothing of another device is lost.",
                      systemImage: "icloud.and.arrow.down")
                    .font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading).background(Theme.chip)
                    .accessibilityIdentifier("lifeReadOnly")
            }
            switch book {
            case .dashboard: LifeDashboard(store: store, open: open, openDay: openDay)
            case .planner: LifePlanner(store: store)
            case .calendar: LifeCalendarView(store: store)
            case .habits: LifeHabitsView(store: store)
            case .goals: LifeGoalsView(store: store)
            case .memories: LifeJournalView(store: store, open: openDay)
            case .review: LifeReviewView(store: store, open: open)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
    }
}

/// A titled box.
struct LifeCard<Content: View>: View {
    let title: String
    var note: String = ""
    var alert = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 6)
                if !note.isEmpty {
                    Text(note).font(.system(size: 13).monospacedDigit()).foregroundStyle(alert ? Color.red : Theme.mute)
                }
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.pane2))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
    }
}

struct CategoryMark: View {
    let category: LifeCategory?
    var body: some View {
        if let category {
            HStack(spacing: 4) {
                Circle().fill(Color(hex: category.color) ?? Theme.accent).frame(width: 8, height: 8)
                Text(category.name)
            }
            .font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1)
        }
    }
}

struct CheckButton: View {
    let done: Bool
    let name: String
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 20))
                .foregroundStyle(done ? Theme.accent : Theme.mute)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(done ? "Done: \(name)" : "Not done: \(name)")
    }
}

/// Time by category: name, time and a bar (never colour alone).
struct CategoryTotals: View {
    let totals: [(id: String, minutes: Int)]
    let settings: LifeSettings

    var body: some View {
        if totals.isEmpty {
            Text("No time planned yet.").font(.system(size: 14)).foregroundStyle(Theme.mute)
        }
        let most = max(1, totals.first?.minutes ?? 1)
        ForEach(totals, id: \.id) { row in
            let category = settings.category(row.id)
            HStack(spacing: 8) {
                Text(category?.name ?? "No category").font(.system(size: 14)).frame(width: 110, alignment: .leading).lineLimit(1)
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(category.flatMap { Color(hex: $0.color) } ?? Theme.mute)
                        .frame(width: g.size.width * CGFloat(row.minutes) / CGFloat(most))
                }
                .frame(height: 10)
                Text(LifeDates.span(row.minutes)).font(.system(size: 13).monospacedDigit()).frame(width: 84, alignment: .trailing)
            }
        }
    }
}

// MARK: - daily planner

/// Time given to something: which item, and which of its parts of the day.
private struct Given: Identifiable {
    let item: LifeItem
    let index: Int
    var alloc: LifeAlloc { item.alloc[index] }
    var id: String { "\(item.id)-\(index)" }
}

private enum PlannerSheet: Identifiable {
    case time(item: String, period: Int)
    case block(item: String, index: Int)
    case task(String)
    case move(task: String, from: String)
    case event(LifeEvent)
    case putOff(LifeEvent)
    case day
    case settings
    var id: String {
        switch self {
        case .time(let t, let p): return "time-\(t)-\(p)"
        case .block(let b, let i): return "block-\(b)-\(i)"
        case .task(let t): return "task-" + t
        case .move(let t, _): return "move-" + t
        case .event(let e): return "event-" + e.id
        case .putOff(let e): return "off-" + e.id
        case .day: return "day"
        case .settings: return "settings"
        }
    }
}

private struct LifePlanner: View {
    let store: LifeStore
    @State private var sheet: PlannerSheet?
    @State private var drafts: [LifeList: String] = [:]

    var body: some View {
        let day = store.day
        let items = store.items(day)
        let plan = store.plan(day, items)
        VStack(spacing: 0) {
            header(day, plan)
            Divider().overlay(Theme.line)
            GeometryReader { g in
                if g.size.width >= 620 {
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView { lists(day, items).padding(12) }.frame(width: g.size.width * 0.46)
                        ScrollView { periods(day, items, plan).padding(12) }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 12) { lists(day, items); periods(day, items, plan) }.padding(12)
                    }
                }
            }
        }
        .sheet(item: $sheet) { s in form(s, day, items) }
    }

    @ViewBuilder
    private func form(_ s: PlannerSheet, _ day: LifeDay, _ items: [LifeItem]) -> some View {
        switch s {
        case .time(let id, let period):
            if let item = items.first(where: { $0.id == id }) {
                let rest = item.minutes - item.given
                TimeSheet(title: item.title, steps: item.task?.subtasks ?? [], period: period, minutes: rest > 0 ? rest : 60, part: nil, remove: nil) { p, m, part in
                    store.edit(day.date) { d in d.setAlloc(id, d.alloc(id) + [LifeAlloc(period: p, minutes: m, part: part)]) }
                }
            }
        case .block(let id, let index):
            if let item = items.first(where: { $0.id == id }), item.alloc.indices.contains(index) {
                let a = item.alloc[index]
                TimeSheet(title: item.title, steps: item.task?.subtasks ?? [], period: a.period ?? 0, minutes: a.minutes, part: a.part, remove: {
                    change(id, index, day.date) { _ in nil }
                }) { p, m, part in
                    change(id, index, day.date) { $0.changed(period: p, minutes: m, part: part) }
                }
            }
        case .task(let id):
            if let t = day.task(id) {
                TaskSheet(task: t, store: store, remove: { store.remove(id, from: day.date) }) { new in
                    store.edit(day.date) { d in d.change(id) { $0 = new } }
                }
            }
        case .move(let task, let from):
            DaySheet(title: "Move to a day", date: LifeDate.add(1, to: max(from, LifeDates.today))) { store.bring(task, from: from, to: $0) }
        case .event(let e): EventSheet(store: store, event: e, isNew: false)
        case .putOff(let e):
            DaySheet(title: "Remind me on", date: LifeDate.add(1, to: day.date)) { d in var x = e; x.remind = d; store.save(x) }
        case .day: DaySheet(title: "Open a day", date: day.date) { store.show($0) }
        case .settings: LifeSettingsSheet(store: store)
        }
    }

    private func change(_ id: String, _ index: Int, _ date: String, _ edit: (LifeAlloc) -> LifeAlloc?) {
        store.edit(date) { d in
            var all = d.alloc(id)
            guard all.indices.contains(index) else { return }
            if let new = edit(all[index]) { all[index] = new } else { all.remove(at: index) }
            d.setAlloc(id, all)
        }
    }

    private func header(_ day: LifeDay, _ plan: LifePlan) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                LifeIconButton("chevron.left", "Previous day") { store.show(LifeDates.add(-1, to: day.date)) }
                Button { sheet = .day } label: {
                    Text(LifeDates.title(day.date)).font(.system(size: 18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .buttonStyle(.plain)
                LifeIconButton("chevron.right", "Next day") { store.show(LifeDates.add(1, to: day.date)) }
                if day.date != LifeDates.today {
                    Button("Today") { store.show(LifeDates.today) }.font(.system(size: 14, weight: .semibold))
                }
                Spacer(minLength: 0)
                if let w = LifeWeather.shared.current(store.settings)?.days.first(where: { $0.date == day.date }) {
                    let look = LifeWeather.look(w.code)
                    Label("\(Int(w.high.rounded()))° / \(Int(w.low.rounded()))°", systemImage: look.symbol)
                        .font(.system(size: 14).monospacedDigit()).foregroundStyle(Theme.mute)
                        .accessibilityLabel("\(look.name), \(Int(w.high.rounded())) to \(Int(w.low.rounded())) degrees")
                }
                LifeIconButton("slider.horizontal.3", "Planner settings") { sheet = .settings }
            }
            HStack {
                Text("Wake \(LifeDates.clock(plan.wake)) · Sleep \(LifeDates.clock(plan.sleep)) · \(LifeDates.span(plan.free)) free")
                    .foregroundStyle(Theme.mute)
                if plan.over > 0 {
                    Label("\(LifeDates.span(plan.over)) more than the day holds", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    // MARK: the three lists

    private func lists(_ day: LifeDay, _ items: [LifeItem]) -> some View {
        let habits = items.filter { $0.habit != nil }, rest = items.filter { $0.habit == nil }
        return VStack(spacing: 12) {
            if day.date == store.today.date && !store.carried.isEmpty { carried }
            ForEach(LifeList.allCases, id: \.self) { list in
                LifeCard(title: list.title) {
                    ForEach(rest.filter { $0.list == list }) { t in row(t, day) }
                    HStack {
                        TextField("Add…", text: Binding(get: { drafts[list] ?? "" }, set: { drafts[list] = $0 }))
                            .submitLabel(.done)
                            .onSubmit { add(list) }
                            .accessibilityIdentifier("add-" + list.rawValue)
                        Button { add(list) } label: { Image(systemName: "plus.circle.fill").font(.system(size: 22)) }
                            .buttonStyle(.plain).foregroundStyle(Theme.accent)
                            .accessibilityLabel("Add to \(list.title)")
                    }
                    .padding(.horizontal, 10).frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Theme.chip))
                }
            }
            if !habits.isEmpty { LifeCard(title: "Habits") { ForEach(habits) { t in row(t, day) } } }
        }
    }

    private func add(_ list: LifeList) {
        let title = (drafts[list] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        drafts[list] = ""
        store.edit { d in d.tasks.append(LifeTask(title: title, list: list, category: list == .study ? "study" : list == .side ? "personal" : nil)) }
    }

    private func row(_ t: LifeItem, _ day: LifeDay) -> some View {
        HStack(spacing: 6) {
            CheckButton(done: t.done, name: t.title) { store.toggle(t, on: day.date) }
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(.system(size: 15)).strikethrough(t.done)
                HStack(spacing: 8) {
                    if let e = t.event {
                        if e.date != day.date { Label(LifeDates.title(e.date), systemImage: "bell") }
                        else { Label(e.start.map(LifeDates.clock) ?? "All day", systemImage: "calendar") }
                    }
                    CategoryMark(category: store.settings.category(t.category))
                    if let first = t.alloc.first {
                        Text((first.period.map { LifeDates.periods[$0] + " · " } ?? "") + LifeDates.span(t.given) + (t.alloc.count > 1 ? " · ×\(t.alloc.count)" : ""))
                    } else if t.minutes > 0 { Text(LifeDates.span(t.minutes)) }
                    if let steps = t.task?.subtasks, !steps.isEmpty { Text("\(steps.filter(\.done).count)/\(steps.count) steps") }
                }
                .font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1)
            }
            Spacer(minLength: 0)
            Menu { options(t, day) } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.mute).frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(t.title)")
        }
        .contentShape(Rectangle())
        .draggable(t.id)
    }

    @ViewBuilder
    private func options(_ t: LifeItem, _ day: LifeDay) -> some View {
        Menu("Plan in…") {
            ForEach(0..<5, id: \.self) { p in Button(LifeDates.periods[p]) { sheet = .time(item: t.id, period: p) } }
        }
        if t.task != nil {
            Button { sheet = .task(t.id) } label: { Label("Edit and steps", systemImage: "pencil") }
            Button { store.edit { $0.shift(t.id, by: -1) } } label: { Label("Move up", systemImage: "arrow.up") }
            Button { store.edit { $0.shift(t.id, by: 1) } } label: { Label("Move down", systemImage: "arrow.down") }
            Button { store.bring(t.id, from: day.date, to: LifeDate.add(1, to: day.date)) } label: { Label("Move to the next day", systemImage: "arrow.right") }
            Button { sheet = .move(task: t.id, from: day.date) } label: { Label("Move to a day…", systemImage: "calendar") }
            Button(role: .destructive) { store.remove(t.id, from: day.date) } label: { Label("Delete", systemImage: "trash") }
        } else {
            if let e = t.event {
                Button { sheet = .event(e) } label: { Label("Open the event", systemImage: "calendar") }
                if e.date > day.date { Button { sheet = .putOff(e) } label: { Label("Remind me later…", systemImage: "bell") } }
            }
            // (the event or habit itself stays)
            Button { store.takeOff(t, from: day.date) } label: {
                Label(t.event.map { $0.date != day.date } == true ? "Dismiss the reminder" : "Take off this day", systemImage: "minus.circle")
            }
        }
    }

    private var carried: some View {
        LifeCard(title: "Carried over", note: "\(store.carried.count)") {
            ForEach(store.carried) { e in LeftTask(store: store, entry: e) { sheet = .move(task: $0.task.id, from: $0.date) } }
        }
    }

    // MARK: the five periods

    private func periods(_ day: LifeDay, _ items: [LifeItem], _ plan: LifePlan) -> some View {
        let given = items.flatMap { item in item.alloc.indices.map { Given(item: item, index: $0) } }
        return VStack(spacing: 12) {
            ForEach(0..<5, id: \.self) { i in
                let p = plan.periods[i]
                LifeCard(title: LifeDates.periods[i],
                         note: p.over > 0 ? "\(LifeDates.span(p.over)) too much" : "\(LifeDates.span(p.planned)) / \(LifeDates.span(p.length))",
                         alert: p.over > 0) {
                    Text("\(LifeDates.clock(p.start)) – \(LifeDates.clock(p.end))")
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.mute)
                    ForEach(given.filter { $0.alloc.period == i }) { b in block(b, day) }
                }
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first, items.contains(where: { $0.id == id }) else { return false }
                    sheet = .time(item: id, period: i)
                    return true
                }
            }
            LifeCard(title: "Time by category", note: LifeDates.span(plan.planned)) {
                CategoryTotals(totals: plan.byCategory, settings: store.settings)
                ForEach(warnings(items), id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(Theme.mute)
                }
            }
        }
    }

    @ViewBuilder
    private func block(_ b: Given, _ day: LifeDay) -> some View {
        let t = b.item, a = b.alloc
        let steps = t.task?.subtasks ?? []
        let step = a.part.flatMap { p in steps.first { $0.id == p } }
        VStack(alignment: .leading, spacing: 4) {
            Button { sheet = .block(item: t.id, index: b.index) } label: {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(store.settings.category(t.category).flatMap { Color(hex: $0.color) } ?? Theme.mute)
                        .frame(width: 4, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(step.map { t.title + " · " + $0.title } ?? t.title).font(.system(size: 15)).strikethrough(t.done || step?.done == true).lineLimit(2)
                        CategoryMark(category: store.settings.category(t.category))
                    }
                    Spacer(minLength: 0)
                    Text(LifeDates.span(a.minutes)).font(.system(size: 13).monospacedDigit())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // (the whole task: its steps, but those with a time of their own)
            let own = Set(t.alloc.compactMap(\.part))
            ForEach(step.map { [$0] } ?? steps.filter { !own.contains($0.id) }) { s in
                HStack(spacing: 4) {
                    CheckButton(done: s.done, name: s.title) {
                        store.edit(day.date) { d in
                            d.change(t.id) { x in if let k = x.subtasks.firstIndex(where: { $0.id == s.id }) { x.subtasks[k].done.toggle() } }
                        }
                    }
                    Text(s.title).font(.system(size: 13)).strikethrough(s.done)
                    Spacer(minLength: 0)
                    if s.minutes > 0 { Text(LifeDates.span(s.minutes)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.mute) }
                }
                .padding(.leading, 12)
            }
        }
    }

    private func warnings(_ items: [LifeItem]) -> [String] {
        var out: [String] = []
        for t in items where !t.done {
            let places = t.alloc.map { "\($0.period ?? -1)" + ($0.part ?? "") }
            if Set(places).count < places.count { out.append("“\(t.title)” is in the same period twice") }
            else if t.minutes > 0 && t.given > t.minutes { out.append("“\(t.title)” has \(LifeDates.span(t.given)) planned, but is meant to take \(LifeDates.span(t.minutes))") }
            if t.task != nil && t.minutes == 0 && t.alloc.isEmpty { out.append("“\(t.title)” has no time yet") }
        }
        return Array(out.prefix(8))
    }
}

// MARK: - sheets

/// How long, in which period, and for which step.
private struct TimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let steps: [LifeSubtask]
    @State var period: Int
    @State var minutes: Int
    @State var part: String?
    let remove: (() -> Void)?
    let save: (Int, Int, String?) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Picker("Period", selection: $period) {
                    ForEach(0..<5, id: \.self) { Text(LifeDates.periods[$0]).tag($0) }
                }
                if !steps.isEmpty {
                    Picker("For", selection: $part) {
                        Text("The whole task").tag(String?.none)
                        ForEach(steps) { Text($0.title).tag(String?.some($0.id)) }
                    }
                    .onChange(of: part) { _, p in if let s = steps.first(where: { $0.id == p }), s.minutes > 0 { minutes = s.minutes } }
                }
                Section("How long") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach([15, 30, 45, 60, 90, 120, 180, 240], id: \.self) { m in
                                Pill(LifeDates.span(m)) { minutes = m }
                            }
                        }
                    }
                    Stepper(LifeDates.span(minutes), value: $minutes, in: 1...1440, step: 5)
                }
                if let remove {
                    Button("Take out of the schedule", role: .destructive) { remove(); dismiss() }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(period, minutes, part); dismiss() } }
            }
        }
    }
}

private struct TaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var task: LifeTask
    let store: LifeStore
    let remove: () -> Void
    let save: (LifeTask) -> Void

    private var planned: Int { task.subtasks.reduce(0) { $0 + $1.minutes } }

    var body: some View {
        let events = store.calendar.from(LifeDates.today, to: "9999").filter { $0.status == .open || $0.id == task.event }
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $task.title)
                    Picker("List", selection: $task.list) {
                        ForEach(LifeList.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    CategoryPicker(categories: store.settings.categories, selection: $task.category)
                    GoalPicker(goals: store.goals.goals, selection: $task.goal)
                    Picker("Prepares for", selection: $task.event) {
                        Text("None").tag(String?.none)
                        ForEach(events) { Text($0.title).tag(String?.some($0.id)) }
                        if let e = task.event, !events.contains(where: { $0.id == e }) {
                            Text(store.calendar.events.first { $0.id == e }?.title ?? "An event that is gone").tag(String?.some(e))
                        }
                    }
                    TextField("Note", text: $task.note, axis: .vertical).lineLimit(1...6)
                }
                Section("How long") {
                    if planned > 0 { Text("\(LifeDates.span(planned)), from its steps") }
                    else { Stepper(task.minutes == 0 ? "Not said" : LifeDates.span(task.minutes), value: $task.minutes, in: 0...1440, step: 15) }
                }
                Section("Steps") {
                    ForEach($task.subtasks) { $s in
                        VStack(alignment: .leading) {
                            TextField("Step", text: $s.title)
                            Stepper(LifeDates.span(s.minutes), value: $s.minutes, in: 0...960, step: 5)
                        }
                    }
                    .onDelete { task.subtasks.remove(atOffsets: $0) }
                    Button("Add step") { task.subtasks.append(LifeSubtask(title: "")) }
                }
                Button("Delete task", role: .destructive) { remove(); dismiss() }
            }
            .navigationTitle("Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        task.subtasks.removeAll { $0.title.trimmingCharacters(in: .whitespaces).isEmpty && $0.minutes == 0 }
                        save(task)
                        dismiss()
                    }
                    .disabled(task.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// A prayer and the minutes before or after it.
private struct AroundEditor: View {
    let title: String
    @Binding var around: LifeSettings.Around

    var body: some View {
        Picker(title, selection: $around.prayer) {
            ForEach(0..<5, id: \.self) { Text(LifeDates.periods[$0]).tag($0) }
        }
        Stepper(around.minutes == 0 ? "At the prayer" : "\(LifeDates.span(abs(around.minutes))) \(around.minutes < 0 ? "before" : "after")",
                value: $around.minutes, in: -720...720, step: 15)
    }
}

private struct LifeSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings: LifeSettings
    @State private var city: String
    @State private var justThisDay: Bool
    @State private var wake: Int
    @State private var sleep: Int
    @State private var widgets: [LifeWidget]
    private let store: LifeStore
    /// the planner's open day, for "this day only"
    private let day: String

    init(store: LifeStore) {
        let s = store.settings, d = store.day, b = store.bounds(d)
        self.store = store
        day = d.date
        _settings = State(initialValue: s)
        _city = State(initialValue: s.city)
        _justThisDay = State(initialValue: d.own != nil)
        _wake = State(initialValue: b.wake)
        _sleep = State(initialValue: b.sleep)
        _widgets = State(initialValue: LifeWidget.shown(s))
    }

    private func weekday(_ d: Int) -> String { LifeDates.date(LifeDate.add(d - 1, to: "2026-01-04")).formatted(.dateTime.weekday(.wide)) }

    private func step(_ w: LifeWidget, _ by: Int) {
        guard let i = widgets.firstIndex(of: w), widgets.indices.contains(i + by) else { return }
        widgets.swapAt(i, i + by)
    }

    var body: some View {
        NavigationStack {
            Form {
                prayers
                days
                categories
                review
                others
                dashboard
            }
            .navigationTitle("Life settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() } }
            }
        }
    }

    private func save() {
        // (parts a newer version added stay, at the end)
        let unknown = settings.dash.filter { LifeWidget(rawValue: $0) == nil }
        if widgets != LifeWidget.shown(settings) { settings.dash = widgets.map(\.rawValue) + unknown }
        store.save(settings)
        let own = justThisDay ? (wake: wake, sleep: sleep % 1440 <= wake ? sleep % 1440 + 1440 : sleep % 1440) : nil
        store.edit(day) { d in d.setOwn(own) }
    }

    private var prayers: some View {
        Section("Prayer times") {
            Picker("City", selection: $city) {
                ForEach(LifeCity.all) { Text($0.name).tag($0.name) }
                // (chosen on another device, by its place)
                if !LifeCity.all.contains(where: { $0.name == city }) { Text(city).tag(city) }
            }
            .onChange(of: city) { _, name in if name != settings.city, let c = LifeCity.all.first(where: { $0.name == name }) { settings.choose(c) } }
            Picker("Method", selection: $settings.method) {
                ForEach(PrayerMethod.all) { Text($0.title).tag($0.id) }
                if !PrayerMethod.all.contains(where: { $0.id == settings.method }) { Text(settings.method).tag(settings.method) }
            }
            Toggle("Asr later (Hanafi)", isOn: $settings.hanafi)
            DisclosureGroup("Minutes added to each time") {
                ForEach(0..<5, id: \.self) { i in
                    Stepper("\(LifeDates.periods[i]): \(settings.offsets[i] > 0 ? "+" : "")\(settings.offsets[i]) min",
                            value: Binding(get: { settings.offsets[i] }, set: { settings.offsets[i] = $0 }), in: -60...60)
                }
            }
        }
    }

    @ViewBuilder private var days: some View {
        Section("Usual day") {
            Picker("The day goes", selection: $settings.dayMode) {
                Text("From Fajr to an hour after Isha").tag(LifeSettings.DayMode.dynamic)
                Text("Around prayers you choose").tag(LifeSettings.DayMode.relative)
                Text("By fixed times").tag(LifeSettings.DayMode.custom)
            }
            switch settings.dayMode {
            case .dynamic: EmptyView()
            case .relative:
                AroundEditor(title: "Wake up around", around: $settings.wakeAt)
                AroundEditor(title: "Sleep around", around: $settings.sleepAt)
            case .custom:
                DatePicker("Wake up", selection: lifeClock($settings.wake), displayedComponents: .hourAndMinute)
                DatePicker("Sleep", selection: lifeClock($settings.sleep), displayedComponents: .hourAndMinute)
            }
        }
        Section("Only " + LifeDates.title(day)) {
            Toggle("This day is different", isOn: $justThisDay)
            if justThisDay {
                DatePicker("Wake up", selection: lifeClock($wake), displayedComponents: .hourAndMinute)
                DatePicker("Sleep", selection: lifeClock($sleep), displayedComponents: .hourAndMinute)
            }
        }
    }

    private var categories: some View {
        Section("Categories") {
            ForEach($settings.categories) { $c in
                HStack {
                    Menu {
                        ForEach(itemColors, id: \.hex) { color in Button(color.name) { c.color = color.hex } }
                    } label: {
                        Circle().fill(Color(hex: c.color) ?? Theme.accent).frame(width: 22, height: 22)
                    }
                    .accessibilityLabel("Colour of \(c.name)")
                    TextField("Name", text: $c.name)
                }
            }
            .onDelete { settings.categories.remove(atOffsets: $0) }
            Button("Add category") {
                settings.categories.append(LifeCategory(name: "New category", color: itemColors[settings.categories.count % itemColors.count].hex))
            }
        }
    }

    private var review: some View {
        Section("Week and review") {
            Picker("The week starts on", selection: $settings.firstWeekday) {
                ForEach(1...7, id: \.self) { Text(weekday($0)).tag($0) }
            }
            Toggle("Weekly review", isOn: $settings.reviewOn)
            if settings.reviewOn {
                Picker("It looks at", selection: $settings.reviewsPrevious) {
                    Text("The week that ends").tag(false)
                    Text("The week before").tag(true)
                }
                Picker("It is asked on", selection: $settings.reviewDay) {
                    Text(settings.reviewsPrevious ? "The week's first day" : "The week's last day").tag(Int?.none)
                    ForEach(1...7, id: \.self) { Text(weekday($0)).tag(Int?.some($0)) }
                }
            }
        }
    }

    @ViewBuilder private var others: some View {
        Section {
            Toggle("Weather", isOn: $settings.weather)
            if settings.weather { Stepper("\(settings.weatherDays) days ahead", value: $settings.weatherDays, in: 1...7) }
        } header: { Text("Weather") } footer: { Text("From Open-Meteo.com. Only the place of the city chosen above is sent.") }
        Section("Calendar and journal") {
            Picker("Past events", selection: $settings.past) {
                Text("Shown").tag(LifeSettings.Past.show); Text("Faded").tag(LifeSettings.Past.fade); Text("Hidden").tag(LifeSettings.Past.hide)
            }
            Stepper(settings.lead == 0 ? "New events remind on the day" : "New events remind \(settings.lead) \(settings.lead == 1 ? "day" : "days") before", value: $settings.lead, in: 0...60)
            Picker("Picture in the journal's list", selection: $settings.variedPictures) {
                Text("Another one each day").tag(true); Text("Always the first").tag(false)
            }
        }
    }

    private var dashboard: some View {
        Section("Dashboard") {
            ForEach(widgets + LifeWidget.allCases.filter { !widgets.contains($0) }) { w in
                HStack {
                    Toggle(w.title, isOn: Binding(get: { widgets.contains(w) }, set: { on in
                        if on { widgets.append(w) } else { widgets.removeAll { $0 == w } }
                    }))
                    if widgets.contains(w) {
                        Button { step(w, -1) } label: { Image(systemName: "chevron.up").frame(width: 30, height: 30) }
                            .disabled(widgets.first == w).accessibilityLabel("\(w.title) up")
                        Button { step(w, 1) } label: { Image(systemName: "chevron.down").frame(width: 30, height: 30) }
                            .disabled(widgets.last == w).accessibilityLabel("\(w.title) down")
                    }
                }
                .buttonStyle(.borderless)
            }
        }
    }
}
