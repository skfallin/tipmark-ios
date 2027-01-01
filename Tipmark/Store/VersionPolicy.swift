import Foundation

enum VersionPolicy {
    /// Tutte per 24 ore, l'ultima di ogni giorno per 30 giorni, l'ultima di ogni mese dopo.
    static func keep(_ dates: [Date], now: Date, calendar: Calendar = .current) -> Set<Date> {
        var out = Set<Date>(), seen = Set<DateComponents>()
        for d in dates.sorted(by: >) {
            let age = now.timeIntervalSince(d)
            if age <= 86400 { out.insert(d); continue }
            let unit: Set<Calendar.Component> = age <= 30 * 86400 ? [.year, .month, .day] : [.year, .month]
            if seen.insert(calendar.dateComponents(unit, from: d)).inserted { out.insert(d) }
        }
        return out
    }
}
