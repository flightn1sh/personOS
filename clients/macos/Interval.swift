import Foundation

struct IntervalRule: Codable {
    let id: String
    let question: String
    let phrases: [String]
    let initialDays: Int

    func matches(_ text: String) -> Bool {
        let clean = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        return phrases.contains { $0.lowercased() == clean }
    }

    func due(_ days: [Date], calendar: Calendar) -> Date? {
        let dates = Set(days.map { calendar.startOfDay(for: $0) }).sorted().suffix(6)
        guard let last = dates.last, initialDays > 0 else { return nil }
        let gaps = zip(dates, dates.dropFirst()).compactMap { pair in
            calendar.dateComponents([.day], from: pair.0, to: pair.1).day
        }.sorted()
        var interval = initialDays
        if !gaps.isEmpty {
            interval = (gaps[(gaps.count - 1)/2] + gaps[gaps.count/2] + 1) / 2
        }
        return calendar.date(byAdding: .day, value: interval, to: last)
    }
}

struct IntervalEntry: Decodable {
    let source: String
    let external_id: String?
}

func dayFormatter() -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
}

func checkIn(_ rule: IntervalRule, entries: [IntervalEntry], now: Date) -> (String, String)? {
    let formatter = dayFormatter()
    let prefix = rule.id + "/"
    let dates = entries.compactMap { item -> Date? in
        guard item.source == "interval", let key = item.external_id, key.hasPrefix(prefix) else { return nil }
        return formatter.date(from: String(key.dropFirst(prefix.count)))
    }
    let calendar = formatter.calendar!
    guard let due = rule.due(dates, calendar: calendar), now >= due,
          let last = dates.max() else { return nil }
    return ("asked." + prefix + formatter.string(from: last), rule.question)
}
