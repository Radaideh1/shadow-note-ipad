import SwiftUI
import ShadowCore

struct LifeGoalsView: View {
    enum Show: String, CaseIterable {
        case current = "Current", later = "Later", finished = "Finished", all = "All"
        func holds(_ s: LifeGoal.Status) -> Bool {
            switch self {
            case .all: return true
            case .current: return s == .active || s == .planned
            case .later: return s == .idea || s == .researching || s == .waiting || s == .paused
            case .finished: return s == .completed || s == .cancelled
            }
        }
    }
    private enum Sheet: Identifiable {
        case goal(LifeGoal, new: Bool), task(LifeGoal), habit(LifeHabit), event(LifeEvent, new: Bool)
        var id: String {
            switch self {
            case .goal(let g, _): return "goal-" + g.id
            case .task(let g): return "task-" + g.id
            case .habit(let h): return "habit-" + h.id
            case .event(let e, _): return "event-" + e.id
            }
        }
    }

    let store: LifeStore
    @State private var show = Show.all
    @State private var category: String?
    @State private var opened: Set<String> = []
    @State private var sheet: Sheet?

    var body: some View {
        let list = ordered()
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                HStack {
                    Text("Goals").font(.system(size: 18, weight: .semibold))
                    Spacer(minLength: 0)
                    Menu {
                        Picker("Category", selection: $category) {
                            Text("All categories").tag(String?.none)
                            ForEach(store.goalNames, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                    } label: {
                        Label(category ?? "All categories", systemImage: "line.3.horizontal.decrease").font(.system(size: 14))
                    }
                    LifeIconButton("plus", "New goal") { sheet = .goal(LifeGoal(title: "", category: category), new: true) }
                }
                Picker("Show", selection: $show) { ForEach(Show.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(spacing: 12) {
                    if list.isEmpty {
                        LifeCard(title: "No goals here") {
                            Text("A goal can wait as an idea for as long as you like. Nothing is planned until you ask for it.").font(.system(size: 14)).foregroundStyle(Theme.mute)
                        }
                    }
                    ForEach(list, id: \.goal.id) { row in card(row.goal).padding(.leading, CGFloat(min(row.depth, 4)) * 20) }
                }
                .padding(12)
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .goal(let g, let new): GoalSheet(store: store, goal: g, isNew: new)
            case .task(let g): GoalTaskSheet(store: store, goal: g)
            case .habit(let h): HabitSheet(store: store, habit: h, isNew: true)
            case .event(let e, let new): EventSheet(store: store, event: e, isNew: new)
            }
        }
    }

    /// Goals under the larger ones they belong to; the most important first.
    private func ordered() -> [(goal: LifeGoal, depth: Int)] {
        let shown = store.goals.goals.filter { show.holds($0.status) && (category == nil || $0.category?.caseInsensitiveCompare(category ?? "") == .orderedSame) }
        let ids = Set(shown.map(\.id))
        var out: [(goal: LifeGoal, depth: Int)] = [], seen: Set<String> = []
        func walk(_ goals: [LifeGoal], _ depth: Int) {
            for g in goals.sorted(by: { ($0.priority.rawValue, $1.target ?? "9", $1.created) > ($1.priority.rawValue, $0.target ?? "9", $0.created) }) where seen.insert(g.id).inserted {
                out.append((g, depth))
                walk(shown.filter { $0.parent == g.id }, depth + 1)
            }
        }
        walk(shown.filter { $0.parent.map { !ids.contains($0) } ?? true }, 0)
        // (two devices could make two goals each other's parent: still shown)
        walk(shown.filter { !seen.contains($0.id) }, 0)
        return out
    }

    private func card(_ g: LifeGoal) -> some View {
        let open = opened.contains(g.id)
        return LifeCard(title: g.title, note: g.status.rawValue.capitalized) {
            HStack(spacing: 10) {
                CategoryMark(category: store.settings.category(named: g.category))
                if g.level != .none { Text(g.level == .year ? "Yearly" : "Monthly") }
                if g.priority != .normal { Label(g.priority == .high ? "High" : "Low", systemImage: g.priority == .high ? "arrow.up" : "arrow.down") }
                if let t = g.target { Text("by " + LifeDates.date(t).formatted(date: .abbreviated, time: .omitted)) }
            }
            .font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1)
            if let p = g.progress {
                HStack(spacing: 8) {
                    LifeBar(part: p, color: store.settings.category(named: g.category).flatMap { Color(hex: $0.color) } ?? Theme.accent)
                    Text(g.milestones.isEmpty ? "\(Int((p * 100).rounded()))%" : "\(g.milestones.filter { $0.done }.count) of \(g.milestones.count)")
                        .font(.system(size: 13).monospacedDigit())
                }
            }
            if open {
                if !g.about.isEmpty { Text(g.about).font(.system(size: 14)) }
                if !g.notes.isEmpty { Text(g.notes).font(.system(size: 14)) }
                ForEach(g.milestones) { m in
                    HStack(spacing: 4) {
                        CheckButton(done: m.done, name: m.title) {
                            var x = g
                            if let i = x.milestones.firstIndex(where: { $0.id == m.id }) { x.milestones[i].check(!m.done, today: LifeDates.today) }
                            store.save(x)
                        }
                        Text(m.title).font(.system(size: 14)).strikethrough(m.done)
                    }
                }
                linked(g)
            }
            HStack(spacing: 16) {
                Button(open ? "Less" : "More") { if open { opened.remove(g.id) } else { opened.insert(g.id) } }
                Button("Edit") { sheet = .goal(g, new: false) }
                Menu("Status") {
                    ForEach(LifeGoal.Status.allCases, id: \.self) { s in Button(s.rawValue.capitalized) { var x = g; x.status = s; store.save(x) } }
                }
                Menu("Make…") {
                    Button { sheet = .task(g) } label: { Label("Task or work session", systemImage: "checklist") }
                    Button { sheet = .habit(LifeHabit(name: g.title, category: store.category(of: g) ?? "personal", start: LifeDates.today, goal: g.id)) } label: { Label("Habit", systemImage: "repeat") }
                    Button { sheet = .event(store.newEvent(g.title, on: g.target ?? LifeDates.today, category: store.category(of: g) ?? "events", goal: g.id), new: true) } label: { Label("Deadline or event", systemImage: "calendar") }
                    Button { sheet = .goal(LifeGoal(title: "", category: g.category, level: g.level == .year ? .month : .none, parent: g.id), new: true) } label: { Label("Smaller goal inside it", systemImage: "target") }
                }
            }
            .font(.system(size: 13, weight: .semibold))
        }
    }

    /// What was made from the goal, in the other books.
    @ViewBuilder
    private func linked(_ g: LifeGoal) -> some View {
        let tasks = store.tasks(for: g)
        ForEach(tasks, id: \.task.id) { e in
            Label("\(e.task.title) · \(LifeDates.title(e.date))", systemImage: e.task.done ? "checkmark.circle.fill" : "circle").font(.system(size: 13))
        }
        ForEach(store.habits.filter { $0.goal == g.id }) { h in Label("\(h.name) · \(scheduleText(h))", systemImage: "repeat").font(.system(size: 13)) }
        ForEach(store.calendar.events.filter { $0.goal == g.id }) { e in
            Button { sheet = .event(e, new: false) } label: { Label("\(e.title) · \(LifeDates.title(e.date))", systemImage: "calendar").font(.system(size: 13)) }
        }
    }
}

private struct GoalSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: LifeStore
    @State var goal: LifeGoal
    let isNew: Bool
    @State private var asking = false

    var body: some View {
        LifeForm(title: isNew ? "New goal" : "Goal", ready: !goal.title.trimmingCharacters(in: .whitespaces).isEmpty, save: {
            goal.milestones.removeAll { $0.title.trimmingCharacters(in: .whitespaces).isEmpty }
            store.save(goal)
        }) {
            Section {
                TextField("Title", text: $goal.title).accessibilityIdentifier("goalTitle")
                TextField("Description", text: $goal.about, axis: .vertical).lineLimit(1...8)
                TextField("Notes and research", text: $goal.notes, axis: .vertical).lineLimit(3...14)
            }
            Section {
                Picker("Status", selection: $goal.status) { ForEach(LifeGoal.Status.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                HStack {
                    Text("Category")
                    TextField("None", text: Binding(get: { goal.category ?? "" }, set: { goal.category = $0.isEmpty ? nil : $0 })).multilineTextAlignment(.trailing)
                    Menu {
                        ForEach(store.goalNames, id: \.self) { n in Button(n) { goal.category = n } }
                    } label: { Image(systemName: "chevron.up.chevron.down").frame(width: 30, height: 30) }
                        .accessibilityLabel("Categories")
                }
                Picker("Priority", selection: $goal.priority) {
                    Text("Low").tag(LifeGoal.Priority.low); Text("Normal").tag(LifeGoal.Priority.normal); Text("High").tag(LifeGoal.Priority.high)
                }
                Picker("Kind", selection: $goal.level) {
                    Text("Any time").tag(LifeGoal.Level.none); Text("Yearly goal").tag(LifeGoal.Level.year); Text("Monthly goal").tag(LifeGoal.Level.month)
                }
                GoalPicker(goals: isNew ? store.goals.goals : store.goals.parents(for: goal.id), selection: $goal.parent, title: "Part of")
                Toggle("Has a date", isOn: Binding(get: { goal.target != nil }, set: { goal.target = $0 ? LifeDate.add(30, to: LifeDates.today) : nil }))
                if goal.target != nil {
                    DatePicker("By", selection: lifeDate(Binding(get: { goal.target ?? LifeDates.today }, set: { goal.target = $0 })), displayedComponents: .date)
                }
            }
            Section("Milestones") {
                ForEach($goal.milestones) { $m in TextField("Milestone", text: $m.title) }
                    .onDelete { goal.milestones.remove(atOffsets: $0) }
                    .onMove { goal.milestones.move(fromOffsets: $0, toOffset: $1) }
                Button("Add milestone") { goal.milestones.append(LifeMilestone(title: "")) }
            }
            if goal.milestones.isEmpty {
                Section("Progress") {
                    Toggle("Set it by hand", isOn: Binding(get: { goal.percent != nil }, set: { goal.percent = $0 ? 0 : nil }))
                    if goal.percent != nil {
                        Stepper("\(goal.percent ?? 0)%", value: Binding(get: { goal.percent ?? 0 }, set: { goal.percent = $0 }), in: 0...100, step: 5)
                    }
                }
            }
            if !isNew {
                Button("Delete goal", role: .destructive) { asking = true }
                    .confirmationDialog("Delete “\(goal.title)”? Its tasks, habits and events stay.", isPresented: $asking, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { store.delete(goal); dismiss() }
                    }
            }
        }
    }
}

/// A task from a goal; with a period it is a work session.
private struct GoalTaskSheet: View {
    let store: LifeStore
    let goal: LifeGoal
    @State private var title = ""
    @State private var date = LifeDates.today
    @State private var list = LifeList.main
    @State private var period = -1
    @State private var minutes = 60

    var body: some View {
        LifeForm(title: goal.title, save: {
            let t = title.trimmingCharacters(in: .whitespaces)
            store.addTask(LifeTask(title: t.isEmpty ? goal.title : t, list: list, category: store.category(of: goal), goal: goal.id), on: date,
                          alloc: period >= 0 ? LifeAlloc(period: period, minutes: minutes) : nil)
        }) {
            TextField("Task (empty: the goal's name)", text: $title)
            DatePicker("Day", selection: lifeDate($date), displayedComponents: .date)
            Picker("List", selection: $list) { ForEach(LifeList.allCases, id: \.self) { Text($0.title).tag($0) } }
            Picker("Time", selection: $period) {
                Text("Not planned yet").tag(-1)
                ForEach(0..<5, id: \.self) { Text(LifeDates.periods[$0]).tag($0) }
            }
            if period >= 0 { Stepper(LifeDates.span(minutes), value: $minutes, in: 5...960, step: 5) }
        }
    }
}
