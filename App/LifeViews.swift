import SwiftUI
import ShadowCore

// MARK: - the books of the Life bag (second column)

struct LifeBooksColumn: View {
    let selected: LifeBook
    let open: (LifeBook) -> Void
    /// shown when this column is alone: back to the bags
    let back: (() -> Void)?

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
            }
            .padding(.leading, back == nil ? 14 : 4).frame(height: 58)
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
    }
}

// MARK: - the open book

struct LifeView: View {
    let store: LifeStore
    let book: LifeBook
    let open: (LifeBook) -> Void

    var body: some View {
        Group {
            switch book {
            case .dashboard: LifeDashboard(store: store, open: open)
            case .planner: LifePlanner(store: store)
            default:
                ContentUnavailableView(book.title, systemImage: book.symbol,
                                       description: Text("Coming in one of the next updates."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
    }
}

/// A titled box.
private struct LifeCard<Content: View>: View {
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

private struct CategoryMark: View {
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

private struct CheckButton: View {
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

// MARK: - dashboard

private struct LifeDashboard: View {
    let store: LifeStore
    let open: (LifeBook) -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 34, weight: .semibold))
                        Text(LifeDates.title(LifeDates.today)).font(.system(size: 16)).foregroundStyle(Theme.mute)
                    }
                    prayers(context.date)
                    tasks
                    planned
                }
                .padding(16)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            // a new day while the app was open
            .onChange(of: LifeDates.key(context.date)) { _, _ in store.reload() }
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
        let list = store.today.open(.main)
        return LifeCard(title: "Today's main tasks", note: store.carried.isEmpty ? "" : "\(store.carried.count) carried over") {
            if list.isEmpty { Text("Nothing yet.").font(.system(size: 14)).foregroundStyle(Theme.mute) }
            ForEach(list) { t in
                HStack(spacing: 6) {
                    CheckButton(done: t.done, name: t.title) {
                        store.editToday { d in if let i = d.tasks.firstIndex(where: { $0.id == t.id }) { d.tasks[i].done.toggle() } }
                    }
                    Text(t.title).font(.system(size: 15)).strikethrough(t.done)
                    Spacer(minLength: 0)
                }
            }
            Button("Open Daily Planner") { store.show(LifeDates.today); open(.planner) }
                .font(.system(size: 14, weight: .semibold))
        }
    }

    private var planned: some View {
        let plan = store.plan(of: store.today)
        return LifeCard(title: "Planned today", note: "\(LifeDates.span(plan.planned)) of \(LifeDates.span(plan.length))") {
            CategoryTotals(plan: plan, settings: store.settings)
        }
    }
}

/// Time by category: name, time and a bar (never colour alone).
private struct CategoryTotals: View {
    let plan: LifePlan
    let settings: LifeSettings

    var body: some View {
        if plan.byCategory.isEmpty {
            Text("No time planned yet.").font(.system(size: 14)).foregroundStyle(Theme.mute)
        }
        let most = max(1, plan.byCategory.first?.minutes ?? 1)
        ForEach(plan.byCategory, id: \.id) { row in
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

private enum PlannerSheet: Identifiable {
    case time(task: String, period: Int)
    case block(String)
    case task(String)
    case settings
    var id: String {
        switch self {
        case .time(let t, let p): return "time-\(t)-\(p)"
        case .block(let b): return "block-" + b
        case .task(let t): return "task-" + t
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
        let plan = store.plan(of: day)
        VStack(spacing: 0) {
            header(day, plan)
            Divider().overlay(Theme.line)
            GeometryReader { g in
                if g.size.width >= 620 {
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView { lists(day).padding(12) }.frame(width: g.size.width * 0.46)
                        ScrollView { periods(day, plan).padding(12) }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 12) { lists(day); periods(day, plan) }.padding(12)
                    }
                }
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .time(let task, let period):
                TimeSheet(title: day.task(task)?.title ?? "", period: period,
                          minutes: day.task(task).map { $0.subtaskMinutes > 0 ? $0.subtaskMinutes : 60 } ?? 60, remove: nil) { p, m in
                    store.edit { d in d.blocks.append(LifeBlock(task: task, period: p, minutes: m)) }
                }
            case .block(let id):
                if let b = day.blocks.first(where: { $0.id == id }) {
                    TimeSheet(title: day.task(b.task)?.title ?? "", period: b.period, minutes: day.minutes(of: b),
                              remove: { store.edit { d in d.blocks.removeAll { $0.id == id } } }) { p, m in
                        store.edit { d in
                            if let i = d.blocks.firstIndex(where: { $0.id == id }) { d.blocks[i].period = p; d.blocks[i].minutes = m }
                        }
                    }
                }
            case .task(let id):
                if let t = day.task(id) {
                    TaskSheet(task: t, categories: store.settings.categories,
                              remove: { store.edit { d in d.remove(task: id) } }) { new in
                        store.edit { d in if let i = d.tasks.firstIndex(where: { $0.id == id }) { d.tasks[i] = new } }
                    }
                }
            case .settings:
                LifeSettingsSheet(settings: store.settings, day: day, save: store.save) { wake, sleep in
                    store.edit { d in d.wake = wake; d.sleep = sleep }
                }
            }
        }
    }

    private func header(_ day: LifeDay, _ plan: LifePlan) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                arrow("chevron.left", "Previous day") { store.show(LifeDates.add(-1, to: day.date)) }
                Text(LifeDates.title(day.date)).font(.system(size: 18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                arrow("chevron.right", "Next day") { store.show(LifeDates.add(1, to: day.date)) }
                if day.date != LifeDates.today {
                    Button("Today") { store.show(LifeDates.today) }.font(.system(size: 14, weight: .semibold))
                }
                Spacer(minLength: 0)
                arrow("slider.horizontal.3", "Planner settings") { sheet = .settings }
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

    private func arrow(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: the three lists

    private func lists(_ day: LifeDay) -> some View {
        VStack(spacing: 12) {
            if day.date == LifeDates.today && !store.carried.isEmpty { carried }
            ForEach(LifeList.allCases, id: \.self) { list in
                LifeCard(title: list.title) {
                    ForEach(day.open(list)) { t in row(t, day) }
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
        }
    }

    private func add(_ list: LifeList) {
        let title = (drafts[list] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        drafts[list] = ""
        store.edit { d in d.tasks.append(LifeTask(title: title, list: list, category: list == .study ? "study" : nil)) }
    }

    private func row(_ t: LifeTask, _ day: LifeDay) -> some View {
        let planned = day.blocks.filter { $0.task == t.id }
        let time = planned.reduce(0) { $0 + day.minutes(of: $1) }
        return HStack(spacing: 6) {
            CheckButton(done: t.done, name: t.title) {
                store.edit { d in if let i = d.tasks.firstIndex(where: { $0.id == t.id }) { d.tasks[i].done.toggle() } }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(.system(size: 15)).strikethrough(t.done)
                HStack(spacing: 8) {
                    CategoryMark(category: store.settings.category(t.category))
                    if !planned.isEmpty {
                        Text("\(LifeDates.periods[planned[0].period]) · \(LifeDates.span(time))" + (planned.count > 1 ? " · ×\(planned.count)" : ""))
                    }
                    if !t.subtasks.isEmpty { Text("\(t.subtasks.filter(\.done).count)/\(t.subtasks.count) steps") }
                }
                .font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1)
            }
            Spacer(minLength: 0)
            Menu {
                Menu("Plan in…") {
                    ForEach(0..<5, id: \.self) { p in Button(LifeDates.periods[p]) { sheet = .time(task: t.id, period: p) } }
                }
                Button { sheet = .task(t.id) } label: { Label("Edit and steps", systemImage: "pencil") }
                Button(role: .destructive) { store.edit { d in d.remove(task: t.id) } } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.mute).frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(t.title)")
        }
        .contentShape(Rectangle())
        .draggable(t.id)
    }

    private var carried: some View {
        LifeCard(title: "Carried over", note: "\(store.carried.count)") {
            ForEach(store.carried, id: \.task.id) { e in
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.task.title).font(.system(size: 15))
                        Text("from " + LifeDates.title(e.date)).font(.system(size: 12)).foregroundStyle(Theme.mute)
                    }
                    Spacer(minLength: 0)
                    Button("Today") { store.bring(e, to: LifeDates.today) }.font(.system(size: 14, weight: .semibold))
                    Menu {
                        Button("Move to tomorrow") { store.bring(e, to: LifeDates.add(1, to: LifeDates.today)) }
                        Button("Move to next week") { store.bring(e, to: LifeDates.add(7, to: LifeDates.today)) }
                        Button(role: .destructive) { store.drop(e) } label: { Label("Delete", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis").foregroundStyle(Theme.mute).frame(width: 36, height: 36).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Options for \(e.task.title)")
                }
            }
        }
    }

    // MARK: the five periods

    private func periods(_ day: LifeDay, _ plan: LifePlan) -> some View {
        VStack(spacing: 12) {
            ForEach(0..<5, id: \.self) { i in
                let p = plan.periods[i]
                LifeCard(title: LifeDates.periods[i],
                         note: p.over > 0 ? "\(LifeDates.span(p.over)) too much" : "\(LifeDates.span(p.planned)) / \(LifeDates.span(p.length))",
                         alert: p.over > 0) {
                    Text("\(LifeDates.clock(p.start)) – \(LifeDates.clock(p.end))")
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.mute)
                    ForEach(day.blocks.filter { $0.period == i }) { b in block(b, day) }
                }
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first, day.task(id) != nil else { return false }
                    sheet = .time(task: id, period: i)
                    return true
                }
            }
            LifeCard(title: "Time by category", note: LifeDates.span(plan.planned)) {
                CategoryTotals(plan: plan, settings: store.settings)
                ForEach(warnings(day), id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(Theme.mute)
                }
            }
        }
    }

    @ViewBuilder
    private func block(_ b: LifeBlock, _ day: LifeDay) -> some View {
        if let t = day.task(b.task) {
            let m = day.minutes(of: b)
            VStack(alignment: .leading, spacing: 4) {
                Button { sheet = .block(b.id) } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(store.settings.category(t.category).flatMap { Color(hex: $0.color) } ?? Theme.mute)
                            .frame(width: 4, height: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.title).font(.system(size: 15)).strikethrough(t.done).lineLimit(2)
                            CategoryMark(category: store.settings.category(t.category))
                        }
                        Spacer(minLength: 0)
                        Text(m > 0 ? LifeDates.span(m) : "no time").font(.system(size: 13).monospacedDigit())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                ForEach(t.subtasks) { s in
                    HStack(spacing: 4) {
                        CheckButton(done: s.done, name: s.title) {
                            store.edit { d in
                                if let i = d.tasks.firstIndex(where: { $0.id == t.id }), let k = d.tasks[i].subtasks.firstIndex(where: { $0.id == s.id }) {
                                    d.tasks[i].subtasks[k].done.toggle()
                                }
                            }
                        }
                        Text(s.title).font(.system(size: 13)).strikethrough(s.done)
                        Spacer(minLength: 0)
                        if s.minutes > 0 { Text(LifeDates.span(s.minutes)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.mute) }
                    }
                    .padding(.leading, 12)
                }
                if b.minutes > 0 && t.subtaskMinutes > b.minutes {
                    Text("Steps add up to \(LifeDates.span(t.subtaskMinutes))").font(.system(size: 12)).foregroundStyle(.red).padding(.leading, 12)
                }
            }
        }
    }

    private func warnings(_ day: LifeDay) -> [String] {
        var out: [String] = []
        for t in day.tasks where t.state == .open {
            let blocks = day.blocks.filter { $0.task == t.id }
            if blocks.count > 1 { out.append("“\(t.title)” is planned \(blocks.count) times") }
            if blocks.contains(where: { day.minutes(of: $0) == 0 }) { out.append("“\(t.title)” has no time set") }
        }
        return out
    }
}

// MARK: - sheets

/// How long, and in which period.
private struct TimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @State var period: Int
    @State var minutes: Int
    let remove: (() -> Void)?
    let save: (Int, Int) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Picker("Period", selection: $period) {
                    ForEach(0..<5, id: \.self) { Text(LifeDates.periods[$0]).tag($0) }
                }
                Section("How long") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach([15, 30, 45, 60, 90, 120, 180, 240], id: \.self) { m in
                                Pill(LifeDates.span(m)) { minutes = m }
                            }
                        }
                    }
                    Stepper(LifeDates.span(minutes), value: $minutes, in: 0...960, step: 5)
                }
                if let remove {
                    Button("Take out of the schedule", role: .destructive) { remove(); dismiss() }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(period, minutes); dismiss() } }
            }
        }
    }
}

private struct TaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var task: LifeTask
    let categories: [LifeCategory]
    let remove: () -> Void
    let save: (LifeTask) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $task.title)
                    Picker("List", selection: $task.list) {
                        ForEach(LifeList.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Category", selection: $task.category) {
                        Text("None").tag(String?.none)
                        ForEach(categories) { Text($0.name).tag(String?.some($0.id)) }
                    }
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
                }
            }
        }
    }
}

private struct LifeCity {
    let name: String, latitude: Double, longitude: Double
    /// hours from Greenwich; nil = this iPad's time zone
    let zone: Double?
    static let all: [LifeCity] = [
        .init(name: "Amman", latitude: 31.95, longitude: 35.93, zone: 3),
        .init(name: "Zarqa", latitude: 32.07, longitude: 36.09, zone: 3),
        .init(name: "Irbid", latitude: 32.56, longitude: 35.85, zone: 3),
        .init(name: "Mafraq", latitude: 32.34, longitude: 36.21, zone: 3),
        .init(name: "Salt", latitude: 32.04, longitude: 35.73, zone: 3),
        .init(name: "Karak", latitude: 31.18, longitude: 35.70, zone: 3),
        .init(name: "Ma'an", latitude: 30.19, longitude: 35.73, zone: 3),
        .init(name: "Aqaba", latitude: 29.53, longitude: 35.01, zone: 3),
        .init(name: "Jerusalem", latitude: 31.78, longitude: 35.22, zone: nil),
        .init(name: "Makkah", latitude: 21.42, longitude: 39.83, zone: 3),
        .init(name: "Madinah", latitude: 24.47, longitude: 39.61, zone: 3),
        .init(name: "Riyadh", latitude: 24.71, longitude: 46.68, zone: 3),
        .init(name: "Dubai", latitude: 25.20, longitude: 55.27, zone: 4),
        .init(name: "Cairo", latitude: 30.04, longitude: 31.24, zone: nil),
        .init(name: "Istanbul", latitude: 41.01, longitude: 28.98, zone: 3),
    ]
}

/// A start or end of the day: around a prayer, or a fixed time.
private struct BoundEditor: View {
    let title: String
    @Binding var bound: LifeBound

    var body: some View {
        Picker(title, selection: $bound.fixed) {
            Text("Around a prayer").tag(false)
            Text("Fixed time").tag(true)
        }
        if bound.fixed {
            DatePicker("At", selection: Binding(
                get: { Calendar.current.date(bySettingHour: bound.clock / 60 % 24, minute: bound.clock % 60, second: 0, of: Date()) ?? Date() },
                set: { let p = Calendar.current.dateComponents([.hour, .minute], from: $0); bound.clock = (p.hour ?? 0) * 60 + (p.minute ?? 0) }
            ), displayedComponents: .hourAndMinute)
        } else {
            Picker("Prayer", selection: $bound.prayer) {
                ForEach(0..<5, id: \.self) { Text(LifeDates.periods[$0]).tag($0) }
            }
            Stepper(bound.offset == 0 ? "At the prayer" : "\(LifeDates.span(abs(bound.offset))) \(bound.offset < 0 ? "before" : "after")",
                    value: $bound.offset, in: -360...360, step: 15)
        }
    }
}

private struct LifeSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings: LifeSettings
    @State private var justThisDay: Bool
    @State private var wake: LifeBound
    @State private var sleep: LifeBound
    let save: (LifeSettings) -> Void
    let saveDay: (LifeBound?, LifeBound?) -> Void

    init(settings: LifeSettings, day: LifeDay, save: @escaping (LifeSettings) -> Void,
         saveDay: @escaping (LifeBound?, LifeBound?) -> Void) {
        _settings = State(initialValue: settings)
        _justThisDay = State(initialValue: day.wake != nil || day.sleep != nil)
        _wake = State(initialValue: day.wake ?? settings.wake)
        _sleep = State(initialValue: day.sleep ?? settings.sleep)
        self.save = save
        self.saveDay = saveDay
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Prayer times") {
                    Picker("City", selection: Binding(get: { settings.city }, set: { name in
                        guard let c = LifeCity.all.first(where: { $0.name == name }) else { return }
                        settings.city = c.name; settings.latitude = c.latitude; settings.longitude = c.longitude; settings.zone = c.zone
                    })) {
                        ForEach(LifeCity.all, id: \.name) { Text($0.name).tag($0.name) }
                    }
                    Picker("Method", selection: $settings.method) {
                        ForEach(PrayerMethod.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Section("Usual day") {
                    BoundEditor(title: "Wake up", bound: $settings.wake)
                    BoundEditor(title: "Sleep", bound: $settings.sleep)
                }
                Section("This day only") {
                    Toggle("This day is different", isOn: $justThisDay)
                    if justThisDay {
                        BoundEditor(title: "Wake up", bound: $wake)
                        BoundEditor(title: "Sleep", bound: $sleep)
                    }
                }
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
            .navigationTitle("Planner settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(settings)
                        saveDay(justThisDay ? wake : nil, justThisDay ? sleep : nil)
                        dismiss()
                    }
                }
            }
        }
    }
}
