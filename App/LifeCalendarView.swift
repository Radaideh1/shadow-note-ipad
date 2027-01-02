import SwiftUI
import ShadowCore

// MARK: - pieces the Life books share

/// A day's record name as a Date for the system's pickers.
@MainActor
func lifeDate(_ key: Binding<String>) -> Binding<Date> {
    Binding(get: { LifeDates.date(key.wrappedValue) }, set: { key.wrappedValue = LifeDates.key($0) })
}

/// Minutes after midnight as a Date for the system's pickers.
@MainActor
func lifeClock(_ minutes: Binding<Int>) -> Binding<Date> {
    Binding(get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60 % 24, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
            set: { let p = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = (p.hour ?? 0) * 60 + (p.minute ?? 0) })
}

struct LifeIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    init(_ symbol: String, _ label: String, action: @escaping () -> Void) { self.symbol = symbol; self.label = label; self.action = action }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Cancel and Save over a form.
struct LifeForm<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var ready = true
    let save: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        NavigationStack {
            Form { content }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() }.disabled(!ready) }
                }
        }
    }
}

struct CategoryPicker: View {
    let categories: [LifeCategory]
    @Binding var selection: String?
    var body: some View {
        Picker("Category", selection: $selection) {
            Text("None").tag(String?.none)
            ForEach(categories) { Text($0.name).tag(String?.some($0.id)) }
        }
    }
}

struct GoalPicker: View {
    let goals: [LifeGoal]
    @Binding var selection: String?
    var title = "Goal"
    var body: some View {
        Picker(title, selection: $selection) {
            Text("None").tag(String?.none)
            ForEach(goals) { Text($0.title).tag(String?.some($0.id)) }
        }
    }
}

/// Choose a day.
struct DaySheet: View {
    let title: String
    @State var date: String
    let save: (String) -> Void
    var body: some View {
        LifeForm(title: title, save: { save(date) }) {
            DatePicker("Day", selection: lifeDate($date), displayedComponents: .date).datePickerStyle(.graphical)
        }
    }
}

struct WeatherStrip: View {
    let settings: LifeSettings
    var body: some View {
        if let r = LifeWeather.shared.current(settings) {
            let days = r.days.filter { $0.date >= LifeDates.wall }.prefix(settings.weatherDays)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(Array(days), id: \.date) { d in
                        let look = LifeWeather.look(d.code)
                        VStack(spacing: 4) {
                            Text(LifeDates.date(d.date).formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 12)).foregroundStyle(Theme.mute)
                            Image(systemName: look.symbol).font(.system(size: 18)).frame(height: 22)
                            Text("\(Int(d.high.rounded()))° / \(Int(d.low.rounded()))°").font(.system(size: 12).monospacedDigit())
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(LifeDates.title(d.date)): \(look.name), \(Int(d.high.rounded())) to \(Int(d.low.rounded())) degrees")
                    }
                }
                Text("Open-Meteo.com").font(.system(size: 10)).foregroundStyle(Theme.mute)
            }
        } else {
            Text(!settings.weather ? "Weather is off." : "No weather yet. It comes when there is internet.")
                .font(.system(size: 13)).foregroundStyle(Theme.mute)
        }
    }
}

// MARK: - calendar

struct LifeCalendarView: View {
    enum Mode: String, CaseIterable { case year = "Year", month = "Month", week = "Week", day = "Day" }
    let store: LifeStore
    @AppStorage("life.calendarMode") private var modeRaw = Mode.month.rawValue
    @State private var date = LifeDates.today
    @State private var editing: LifeEvent?
    @State private var isNew = false

    private var mode: Mode { Mode(rawValue: modeRaw) ?? .month }

    var body: some View {
        // every event once by its day: the grids look up, they do not search
        let events = Dictionary(grouping: store.calendar.events.filter { store.settings.past != .hide || $0.date >= LifeDates.today }, by: \.date)
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(spacing: 12) {
                    switch mode {
                    case .year: year(events)
                    case .month: month(events)
                    case .week: week(events)
                    case .day: day(date, events)
                    }
                    if mode != .year && store.settings.weather {
                        LifeCard(title: "Weather", note: store.settings.city) { WeatherStrip(settings: store.settings) }
                    }
                }
                .padding(12)
            }
        }
        .sheet(item: $editing) { e in EventSheet(store: store, event: e, isNew: isNew) }
    }

    private var header: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                LifeIconButton("chevron.left", "Earlier") { go(-1) }
                Text(title).font(.system(size: 18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                LifeIconButton("chevron.right", "Later") { go(1) }
                Button("Today") { date = LifeDates.today }.font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
                LifeIconButton("plus", "New event") { add(date) }
            }
            Picker("View", selection: $modeRaw) { ForEach(Mode.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
                .pickerStyle(.segmented)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var title: String {
        let d = LifeDates.date(date)
        switch mode {
        case .year: return String(date.prefix(4))
        case .month: return d.formatted(.dateTime.month(.wide).year())
        case .week:
            let w = LifeDate.week(of: date, first: store.settings.firstWeekday)
            return LifeDates.date(w[0]).formatted(.dateTime.day().month()) + " – " + LifeDates.date(w[6]).formatted(.dateTime.day().month())
        case .day: return LifeDates.title(date)
        }
    }

    private func go(_ n: Int) {
        switch mode {
        case .year: date = LifeDate.addMonths(12 * n, to: LifeDate.month(date)) + "-01"
        case .month: date = LifeDate.addMonths(n, to: LifeDate.month(date)) + "-01"
        case .week: date = LifeDate.add(7 * n, to: date)
        case .day: date = LifeDate.add(n, to: date)
        }
    }

    private func add(_ day: String) { isNew = true; editing = store.newEvent(on: day) }
    private func open(_ e: LifeEvent) { isNew = false; editing = e }
    private func show(_ day: String) { date = day; modeRaw = Mode.day.rawValue }

    private var weekdays: some View {
        HStack(spacing: 2) {
            ForEach(LifeDate.week(of: date, first: store.settings.firstWeekday), id: \.self) { d in
                Text(LifeDates.date(d).formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 12)).foregroundStyle(Theme.mute).frame(maxWidth: .infinity)
            }
        }
    }

    /// The month's days in weeks, with nil where another month is.
    private func weeks(_ month: String) -> [[String?]] {
        let days = LifeDate.days(ofMonth: month)
        let lead = (LifeDate.weekday(days[0]) - store.settings.firstWeekday + 7) % 7
        var cells: [String?] = Array(repeating: nil, count: lead) + days.map { $0 }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    private func month(_ events: [String: [LifeEvent]]) -> some View {
        VStack(spacing: 2) {
            weekdays
            ForEach(Array(weeks(LifeDate.month(date)).enumerated()), id: \.offset) { _, week in
                HStack(spacing: 2) {
                    ForEach(0..<7, id: \.self) { i in
                        if let d = week[i] { monthCell(d, events[d] ?? []) } else { Color.clear.frame(maxWidth: .infinity, minHeight: 84) }
                    }
                }
            }
        }
    }

    private func monthCell(_ d: String, _ events: [LifeEvent]) -> some View {
        Button { show(d) } label: {
            VStack(alignment: .leading, spacing: 2) {
                number(d, size: 13)
                ForEach(events.prefix(2)) { e in
                    HStack(spacing: 3) {
                        Circle().fill(color(e)).frame(width: 6, height: 6)
                        Text(e.title).font(.system(size: 11)).strikethrough(e.status == .cancelled).lineLimit(1)
                    }
                }
                if events.count > 2 { Text("+\(events.count - 2) more").font(.system(size: 10)).foregroundStyle(Theme.mute) }
                Spacer(minLength: 0)
            }
            .padding(5)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.pane2))
            .opacity(d < LifeDates.today && store.settings.past != .show ? 0.65 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LifeDates.title(d) + (events.isEmpty ? "" : ", \(events.count) events"))
    }

    private func number(_ d: String, size: CGFloat) -> some View {
        let now = d == LifeDates.today
        return Text("\(Int(d.suffix(2)) ?? 0)")
            .font(.system(size: size, weight: now ? .bold : .regular).monospacedDigit())
            .foregroundStyle(now ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, now ? 5 : 0)
            .background { if now { Capsule().fill(Theme.accent) } }
    }

    private func year(_ events: [String: [LifeEvent]]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12, alignment: .top)], spacing: 12) {
            ForEach(1...12, id: \.self) { m in
                let month = String(LifeDate.key(Int(date.prefix(4)) ?? 2027, m, 1).prefix(7))
                Button { date = month + "-01"; modeRaw = Mode.month.rawValue } label: {
                    LifeCard(title: LifeDates.date(month + "-01").formatted(.dateTime.month(.wide))) {
                        VStack(spacing: 1) {
                            ForEach(Array(weeks(month).enumerated()), id: \.offset) { _, week in
                                HStack(spacing: 0) {
                                    ForEach(0..<7, id: \.self) { i in
                                        VStack(spacing: 0) {
                                            if let d = week[i] {
                                                number(d, size: 10)
                                                Circle().fill(events[d] == nil ? .clear : Theme.accent).frame(width: 4, height: 4)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, minHeight: 18)
                                    }
                                }
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func week(_ events: [String: [LifeEvent]]) -> some View {
        ForEach(LifeDate.week(of: date, first: store.settings.firstWeekday), id: \.self) { d in
            LifeCard(title: LifeDates.title(d), note: d == LifeDates.today ? "Today" : "") {
                ForEach(LifeCalendar(events: events[d] ?? []).on(d)) { row($0) }
                HStack(spacing: 16) {
                    Button("Open day") { show(d) }
                    Button("Add event") { add(d) }
                }
                .font(.system(size: 13, weight: .semibold))
            }
        }
    }

    @ViewBuilder
    private func day(_ d: String, _ events: [String: [LifeEvent]]) -> some View {
        let list = LifeCalendar(events: events[d] ?? []).on(d)
        LifeCard(title: "Events", note: "\(list.count)") {
            if list.isEmpty { Text("Nothing on this day.").font(.system(size: 14)).foregroundStyle(Theme.mute) }
            ForEach(list) { row($0) }
            Button("Add event") { add(d) }.font(.system(size: 14, weight: .semibold))
        }
        let reminders = store.calendar.reminders(on: d)
        if !reminders.isEmpty {
            LifeCard(title: "Reminders on this day") { ForEach(reminders) { row($0, showDate: true) } }
        }
    }

    private func color(_ e: LifeEvent) -> Color { store.settings.category(e.category).flatMap { Color(hex: $0.color) } ?? Theme.accent }

    private func row(_ e: LifeEvent, showDate: Bool = false) -> some View { EventRow(event: e, settings: store.settings, showDate: showDate) { open(e) } }
}

struct EventRow: View {
    let event: LifeEvent
    let settings: LifeSettings
    var showDate = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(settings.category(event.category).flatMap { Color(hex: $0.color) } ?? Theme.accent).frame(width: 4, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(.system(size: 15)).strikethrough(event.status == .cancelled).lineLimit(2)
                    Text(details).font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1)
                }
                Spacer(minLength: 0)
                if event.status == .done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).accessibilityLabel("Done") }
                if event.remind != nil { Image(systemName: "bell").font(.system(size: 13)).foregroundStyle(Theme.mute).accessibilityLabel("Has a reminder") }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var details: String {
        var parts: [String] = []
        if showDate { parts.append(LifeDates.title(event.date)) }
        if let s = event.start { parts.append(LifeDates.clock(s) + (event.end.map { " – " + LifeDates.clock($0) } ?? "")) } else { parts.append("All day") }
        if let c = settings.category(event.category) { parts.append(c.name) }
        if !event.location.isEmpty { parts.append(event.location) }
        return parts.joined(separator: " · ")
    }
}

struct EventSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: LifeStore
    @State var event: LifeEvent
    let isNew: Bool
    @State private var preparing = false
    @State private var asking = false
    @State private var prepare = ""
    @State private var prepareOn = LifeDates.today

    /// a date is chosen for the reminder instead of a number of days
    @State private var byDate = false

    /// -1 none, -2 a date of its own
    private var reminder: Binding<Int> {
        Binding(get: { byDate && event.remind != nil ? -2 : event.remindDays ?? -1 }, set: { n in
            byDate = n == -2
            if n == -2 { event.remind = event.remind ?? event.date } else { event.remind = n < 0 ? nil : LifeDate.add(-n, to: event.date) }
        })
    }
    private var leads: [Int] { Set([0, 1, 2, 3, 5, 7, 14, 30, store.settings.lead, event.remindDays ?? 0]).sorted() }

    var body: some View {
        LifeForm(title: isNew ? "New event" : "Event", ready: !event.title.trimmingCharacters(in: .whitespaces).isEmpty, save: save) {
            Section {
                TextField("Title", text: $event.title).accessibilityIdentifier("eventTitle")
                DatePicker("Date", selection: lifeDate($event.date), displayedComponents: .date)
                Toggle("All day", isOn: Binding(get: { event.start == nil }, set: { event.start = $0 ? nil : 540; event.end = $0 ? nil : 600 }))
                if event.start != nil {
                    DatePicker("Starts", selection: lifeClock(Binding(get: { event.start ?? 540 }, set: { n in
                        let length = max(15, (event.end ?? n + 60) - (event.start ?? n))
                        event.start = n
                        event.end = min(1439, n + length)
                    })), displayedComponents: .hourAndMinute)
                    DatePicker("Ends", selection: lifeClock(Binding(get: { event.end ?? 600 }, set: { event.end = max($0, event.start ?? 0) })), displayedComponents: .hourAndMinute)
                }
                TextField("Place", text: $event.location)
            }
            Section {
                Picker("Reminder", selection: reminder) {
                    Text("None").tag(-1)
                    ForEach(leads, id: \.self) { Text($0 == 0 ? "On the day" : $0 == 1 ? "1 day before" : $0 < 0 ? "After its date" : "\($0) days before").tag($0) }
                    Text("On a date…").tag(-2)
                }
                if byDate, event.remind != nil {
                    DatePicker("Remind on", selection: lifeDate(Binding(get: { event.remind ?? event.date }, set: { event.remind = $0 })), displayedComponents: .date)
                }
            } footer: {
                Text(event.remind.map { "Shows in the Daily Planner's main tasks from \(LifeDates.title($0)) until the event." } ?? "Shows in the Daily Planner on its own day only.")
            }
            Section {
                CategoryPicker(categories: store.settings.categories, selection: $event.category)
                GoalPicker(goals: store.goals.goals, selection: $event.goal)
                Picker("Status", selection: $event.status) { ForEach(LifeEvent.Status.allCases, id: \.self) { Text($0.title).tag($0) } }
                TextField("Notes", text: $event.notes, axis: .vertical).lineLimit(2...8)
            }
            Section {
                Toggle("Add a task to prepare", isOn: $preparing)
                if preparing {
                    TextField("What to prepare", text: $prepare)
                    DatePicker("On", selection: lifeDate($prepareOn), displayedComponents: .date)
                }
            }
            if !isNew {
                Button("Delete event", role: .destructive) { asking = true }
                    .confirmationDialog("Delete “\(event.title)”?", isPresented: $asking, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { store.delete(event); dismiss() }
                    }
            }
        }
    }

    private func save() {
        store.save(event)
        if preparing {
            let title = prepare.trimmingCharacters(in: .whitespaces)
            store.addTask(LifeTask(title: title.isEmpty ? "Prepare: " + event.title : title, list: .main, category: event.category, goal: event.goal, event: event.id), on: prepareOn)
        }
    }
}
