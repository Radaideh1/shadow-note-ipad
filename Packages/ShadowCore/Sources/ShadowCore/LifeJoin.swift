import Foundation

/// A day of the planner, or a month of habits, that was changed on two devices while they could not reach each other.
/// (A task one device took away while the other was offline can come back; that is better than losing one.)
enum LifeJoin {
    static func joins(_ id: String) -> Bool { id.hasPrefix("life-d-") || id.hasPrefix("life-m-") }

    /// The newer copy, with what only the older one has.
    static func join(_ newer: Doc, with older: Doc) -> Doc {
        var out = newer
        if newer.id.hasPrefix("life-d-") {
            out.raw = day(newer.raw, adding: older.raw)
        } else {
            for key in ["done", "part"] {
                var all = newer.raw[key]?.object ?? [:]
                for (habit, days) in older.raw[key]?.object ?? [:] {
                    all[habit] = .object((all[habit]?.object ?? [:]).merging(days.object ?? [:]) { new, _ in new })
                }
                if !all.isEmpty { out.raw[key] = .object(all) }
            }
        }
        return out
    }

    /// The day with the tasks whose ids it does not have, and the events' and habits' times it does not have.
    static func day(_ day: [String: JSON], adding other: [String: JSON]) -> [String: JSON] {
        var out = day
        let tasks = day["tasks"]?.array ?? []
        let have = Set(tasks.compactMap { $0["id"]?.string })
        let new = (other["tasks"]?.array ?? []).filter { t in t["id"]?.string.map { !have.contains($0) } ?? false }
        if !new.isEmpty { out["tasks"] = .array(tasks + new) }
        let extra = (day["extra"]?.object ?? [:]).merging(other["extra"]?.object ?? [:]) { mine, _ in mine }
        if !extra.isEmpty { out["extra"] = .object(extra) }
        return out
    }
}
