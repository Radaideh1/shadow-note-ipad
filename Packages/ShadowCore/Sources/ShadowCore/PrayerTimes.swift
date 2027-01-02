import Foundation

public enum PrayerMethod: String, Codable, CaseIterable, Sendable {
    case jordan, mwl, makkah, egypt, isna

    public var title: String {
        switch self {
        case .jordan: return "Jordan (Awqaf)"
        case .mwl: return "Muslim World League"
        case .makkah: return "Umm al-Qura"
        case .egypt: return "Egypt"
        case .isna: return "North America"
        }
    }
    /// degrees of the sun below the horizon at Fajr
    var fajr: Double {
        switch self {
        case .jordan, .mwl: return 18
        case .makkah: return 18.5
        case .egypt: return 19.5
        case .isna: return 15
        }
    }
    /// degrees at Isha, or nil for a fixed time after Maghrib
    var isha: Double? {
        switch self {
        case .jordan: return 18
        case .mwl: return 17
        case .makkah: return nil
        case .egypt: return 17.5
        case .isna: return 15
        }
    }
    /// minutes Maghrib is after sunset
    var maghribDelay: Double { self == .jordan ? 5 : 0 }
}

/// The usual astronomical formulas (as in praytimes.org), good to a minute or two.
public enum PrayerTimes {
    /// Fajr, Dhuhr, Asr, Maghrib, Isha in minutes after midnight, local time `zone` hours from Greenwich.
    public static func compute(year: Int, month: Int, day: Int, latitude: Double, longitude: Double,
                               zone: Double, method: PrayerMethod) -> [Int] {
        // days since 1 January 2000, noon
        var y = year, m = month
        if m <= 2 { y -= 1; m += 12 }
        let a = (Double(y) / 100).rounded(.down)
        let b = 2 - a + (a / 4).rounded(.down)
        let julian = (365.25 * Double(y + 4716)).rounded(.down) + (30.6001 * Double(m + 1)).rounded(.down) + Double(day) + b - 1524.5
        let d = julian + 0.5 - longitude / 360 - 2451545.0

        func rad(_ x: Double) -> Double { x * .pi / 180 }
        func deg(_ x: Double) -> Double { x * 180 / .pi }
        func wrap(_ x: Double, _ n: Double) -> Double { let r = x.truncatingRemainder(dividingBy: n); return r < 0 ? r + n : r }

        let g = rad(wrap(357.529 + 0.98560028 * d, 360))
        let q = wrap(280.459 + 0.98564736 * d, 360)
        let l = rad(wrap(q + 1.915 * sin(g) + 0.020 * sin(2 * g), 360))
        let e = rad(23.439 - 0.00000036 * d)
        let ra = wrap(deg(atan2(cos(e) * sin(l), cos(l))) / 15, 24)
        let decl = asin(sin(e) * sin(l))
        var eqt = q / 15 - ra
        if eqt > 12 { eqt -= 24 }
        if eqt < -12 { eqt += 24 }
        let noon = 12 + zone - longitude / 15 - eqt
        let lat = rad(latitude)

        // hours between noon and the sun being at this height
        func hours(altitude: Double) -> Double {
            let x = (sin(altitude) - sin(decl) * sin(lat)) / (cos(decl) * cos(lat))
            return deg(acos(min(1, max(-1, x)))) / 15
        }
        let fajr = noon - hours(altitude: rad(-method.fajr))
        let asr = noon + hours(altitude: atan(1 / (1 + tan(abs(lat - decl)))))
        let maghrib = noon + hours(altitude: rad(-0.833)) + method.maghribDelay / 60
        let isha = method.isha.map { noon + hours(altitude: rad(-$0)) } ?? maghrib + 1.5
        return [fajr, noon, asr, maghrib, isha].map { Int(($0 * 60).rounded()) }
    }
}
