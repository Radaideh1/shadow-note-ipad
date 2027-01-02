import Foundation

/// How Fajr and Isha are reckoned. The same list as on the PC.
public struct PrayerMethod: Identifiable, Equatable, Sendable {
    public let id: String, title: String
    /// degrees of the sun below the horizon at Fajr
    let fajr: Double
    /// the same at Isha; with `minutes` the time after sunset instead
    let isha: Double
    let minutes: Bool
    /// minutes Maghrib is after sunset
    let sunset: Double

    private init(_ id: String, _ title: String, _ fajr: Double, _ isha: Double, minutes: Bool = false, sunset: Double = 0) {
        self.id = id; self.title = title; self.fajr = fajr; self.isha = isha; self.minutes = minutes; self.sunset = sunset
    }

    public static let all = [
        PrayerMethod("jordan", "Jordan (Ministry of Awqaf)", 18, 18, sunset: 5),
        PrayerMethod("mwl", "Muslim World League", 18, 17),
        PrayerMethod("egypt", "Egyptian General Authority", 19.5, 17.5),
        PrayerMethod("makkah", "Umm al-Qura, Makkah", 18.5, 90, minutes: true),
        PrayerMethod("gulf", "Gulf region", 19.5, 90, minutes: true),
        PrayerMethod("kuwait", "Kuwait", 18, 17.5),
        PrayerMethod("qatar", "Qatar", 18, 90, minutes: true),
        PrayerMethod("karachi", "Karachi (Islamic Sciences)", 18, 18),
        PrayerMethod("turkey", "Turkey (Diyanet)", 18, 17),
        PrayerMethod("france", "France (UOIF)", 12, 12),
        PrayerMethod("isna", "North America (ISNA)", 15, 15)]

    /// (a name that is not known is reckoned like the Muslim World League's)
    public static func named(_ id: String) -> PrayerMethod { all.first { $0.id == id } ?? all[1] }
}

public struct LifeCity: Identifiable, Equatable, Sendable {
    public let name: String, zone: String, method: String
    public let latitude: Double, longitude: Double
    public var id: String { name }

    private init(_ name: String, _ zone: String, _ method: String, _ latitude: Double, _ longitude: Double) {
        self.name = name; self.zone = zone; self.method = method; self.latitude = latitude; self.longitude = longitude
    }

    /// The city that stands for this device's time zone.
    public static var here: LifeCity { all.first { $0.zone == TimeZone.current.identifier } ?? all[0] }

    public static let all = [
        LifeCity("Amman", "Asia/Amman", "jordan", 31.95, 35.93), LifeCity("Irbid", "Asia/Amman", "jordan", 32.55, 35.85),
        LifeCity("Zarqa", "Asia/Amman", "jordan", 32.07, 36.09), LifeCity("Aqaba", "Asia/Amman", "jordan", 29.53, 35.01),
        LifeCity("Karak", "Asia/Amman", "jordan", 31.18, 35.70), LifeCity("Mafraq", "Asia/Amman", "jordan", 32.34, 36.21),
        LifeCity("Salt", "Asia/Amman", "jordan", 32.04, 35.73), LifeCity("Ma'an", "Asia/Amman", "jordan", 30.19, 35.73),
        LifeCity("Jerusalem", "Asia/Hebron", "jordan", 31.78, 35.23),
        LifeCity("Ramallah", "Asia/Hebron", "jordan", 31.90, 35.20), LifeCity("Gaza", "Asia/Gaza", "egypt", 31.50, 34.47),
        LifeCity("Damascus", "Asia/Damascus", "mwl", 33.51, 36.29), LifeCity("Beirut", "Asia/Beirut", "mwl", 33.89, 35.50),
        LifeCity("Baghdad", "Asia/Baghdad", "mwl", 33.31, 44.37), LifeCity("Basra", "Asia/Baghdad", "mwl", 30.51, 47.78),
        LifeCity("Riyadh", "Asia/Riyadh", "makkah", 24.71, 46.68), LifeCity("Makkah", "Asia/Riyadh", "makkah", 21.42, 39.83),
        LifeCity("Madinah", "Asia/Riyadh", "makkah", 24.47, 39.61), LifeCity("Jeddah", "Asia/Riyadh", "makkah", 21.49, 39.19),
        LifeCity("Dammam", "Asia/Riyadh", "makkah", 26.43, 50.10), LifeCity("Kuwait City", "Asia/Kuwait", "kuwait", 29.38, 47.99),
        LifeCity("Doha", "Asia/Qatar", "qatar", 25.29, 51.53), LifeCity("Manama", "Asia/Bahrain", "gulf", 26.23, 50.59),
        LifeCity("Dubai", "Asia/Dubai", "gulf", 25.20, 55.27), LifeCity("Abu Dhabi", "Asia/Dubai", "gulf", 24.45, 54.38),
        LifeCity("Muscat", "Asia/Muscat", "gulf", 23.59, 58.41), LifeCity("Sanaa", "Asia/Aden", "makkah", 15.37, 44.19),
        LifeCity("Cairo", "Africa/Cairo", "egypt", 30.04, 31.24), LifeCity("Alexandria", "Africa/Cairo", "egypt", 31.20, 29.92),
        LifeCity("Khartoum", "Africa/Khartoum", "egypt", 15.50, 32.56), LifeCity("Tripoli", "Africa/Tripoli", "egypt", 32.89, 13.19),
        LifeCity("Tunis", "Africa/Tunis", "mwl", 36.81, 10.18), LifeCity("Algiers", "Africa/Algiers", "mwl", 36.75, 3.06),
        LifeCity("Casablanca", "Africa/Casablanca", "mwl", 33.57, -7.59), LifeCity("Istanbul", "Europe/Istanbul", "turkey", 41.01, 28.98),
        LifeCity("Ankara", "Europe/Istanbul", "turkey", 39.93, 32.86), LifeCity("Tehran", "Asia/Tehran", "mwl", 35.69, 51.39),
        LifeCity("Karachi", "Asia/Karachi", "karachi", 24.86, 67.01), LifeCity("Lahore", "Asia/Karachi", "karachi", 31.55, 74.34),
        LifeCity("Delhi", "Asia/Kolkata", "karachi", 28.61, 77.21), LifeCity("Dhaka", "Asia/Dhaka", "karachi", 23.81, 90.41),
        LifeCity("Kuala Lumpur", "Asia/Kuala_Lumpur", "mwl", 3.14, 101.69), LifeCity("Jakarta", "Asia/Jakarta", "mwl", -6.21, 106.85),
        LifeCity("London", "Europe/London", "mwl", 51.51, -0.13), LifeCity("Paris", "Europe/Paris", "france", 48.86, 2.35),
        LifeCity("Berlin", "Europe/Berlin", "mwl", 52.52, 13.41), LifeCity("Amsterdam", "Europe/Amsterdam", "mwl", 52.37, 4.90),
        LifeCity("Stockholm", "Europe/Stockholm", "mwl", 59.33, 18.07), LifeCity("Madrid", "Europe/Madrid", "mwl", 40.42, -3.70),
        LifeCity("Rome", "Europe/Rome", "mwl", 41.90, 12.50), LifeCity("Moscow", "Europe/Moscow", "mwl", 55.76, 37.62),
        LifeCity("New York", "America/New_York", "isna", 40.71, -74.01), LifeCity("Chicago", "America/Chicago", "isna", 41.88, -87.63),
        LifeCity("Los Angeles", "America/Los_Angeles", "isna", 34.05, -118.24), LifeCity("Toronto", "America/Toronto", "isna", 43.65, -79.38),
        LifeCity("Sydney", "Australia/Sydney", "mwl", -33.87, 151.21)]
}

/// The five prayers, reckoned from the sun step by step as the PC does, so both show the same minutes.
/// Where the sun does not go down far enough in summer, Fajr and Isha take a part of the night.
public enum PrayerTimes {
    private static func sind(_ d: Double) -> Double { sin(d * .pi / 180) }
    private static func cosd(_ d: Double) -> Double { cos(d * .pi / 180) }
    private static func tand(_ d: Double) -> Double { tan(d * .pi / 180) }

    /// degrees, and hours the sun is ahead
    private static func sun(_ julian: Double) -> (declination: Double, equation: Double) {
        let d = julian - 2451545.0, k = 180 / Double.pi
        let g = (357.529 + 0.98560028 * d).truncatingRemainder(dividingBy: 360)
        let q = (280.459 + 0.98564736 * d).truncatingRemainder(dividingBy: 360)
        let l = q + 1.915 * sind(g) + 0.020 * sind(2 * g), e = 23.439 - 0.00000036 * d
        let ra = atan2(cosd(e) * sind(l), cosd(l)) * k / 15
        var eq = q / 15 - ra
        eq -= 24 * (eq / 24).rounded()
        return (asin(sind(e) * sind(l)) * k, eq)
    }

    /// Fajr, Dhuhr, Asr, Maghrib, Isha in minutes after midnight. `day`: since 1 January 1970;
    /// `zone`: minutes from Greenwich; `offsets`: minutes added by hand.
    public static func compute(day number: Int, latitude: Double, longitude: Double, zone: Int, method: PrayerMethod,
                               hanafi: Bool = false, offsets: [Int] = [0, 0, 0, 0, 0]) -> [Int] {
        let noon = 12 - longitude / 15, day = Double(number) + 2440587.5 // midnight in Greenwich
        // hours after that midnight
        func transit(_ guess: Double) -> Double { noon - sun(day + guess / 24).equation }
        func angle(_ altitude: Double, _ guess: Double) -> Double { // not a number: never
            let dec = sun(day + guess / 24).declination
            return acos((sind(altitude) - sind(latitude) * sind(dec)) / (cosd(latitude) * cosd(dec))) * 180 / .pi / 15
        }
        func when(_ altitude: Double, _ side: Double) -> Double { // -1 before noon, 1 after
            var t = noon + side * 6
            for _ in 0..<4 {
                let h = angle(altitude, t)
                if h.isNaN { return h }
                t = transit(t) + side * h
            }
            return t
        }
        let dhuhr = transit(noon)
        var rise = when(-0.833, -1), set = when(-0.833, 1)
        // the sun does not rise, or does not set: a day of even halves stands in for it
        if rise.isNaN || set.isNaN { rise = dhuhr - 6; set = dhuhr + 6 }
        let night = 24 - (set - rise)
        var asr = dhuhr + 3
        for _ in 0..<4 {
            let dec = sun(day + asr / 24).declination
            let altitude = atan(1 / ((hanafi ? 2 : 1) + tand(abs(latitude - dec)))) * 180 / .pi
            let h = angle(altitude, asr)
            if h.isNaN { break }
            asr = transit(asr) + h
        }
        if asr >= set { asr = (dhuhr + set) / 2 }
        var fajr = when(-method.fajr, -1)
        let early = method.fajr / 60 * night
        if fajr.isNaN || rise - fajr > early { fajr = rise - early }
        var isha = method.minutes ? set + method.isha / 60 : when(-method.isha, 1)
        if !method.minutes {
            let late = method.isha / 60 * night
            if isha.isNaN || isha - set > late { isha = set + late }
        }
        var last = -1440
        return [fajr, dhuhr + 1.0 / 60, asr, set + method.sunset / 60, isha].enumerated().map { i, h -> Int in
            last = max(last + 1, Int((h * 60).rounded())) // (a night can be a minute long)
            return last + zone + (offsets.indices.contains(i) ? offsets[i] : 0)
        }
    }
}
