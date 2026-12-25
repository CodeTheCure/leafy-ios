import Foundation

/// Calendar dates ("on December 30", "the 5th of January", "the day after tomorrow", "next Monday")
/// and the guard that stops a half-understood date from becoming the wrong day.
extension TimeGrammar {
    static let monthNames = ["january", "february", "march", "april", "may", "june", "july", "august",
                             "september", "october", "november", "december"]
    /// A rolled-over date further away than this was more likely meant as the one just past.
    private static let furthestRolloverDays = 300

    private static let partPattern = #"(?: (morning|afternoon|evening|night))?"#
    private static let monthPattern = "(january|february|march|april|may|june|july|august|september|october|november|december"
        + "|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec)"
    private static let dayAfterRX = RX(#"^(?:the )?day after tomorrow"# + partPattern + "$")
    private static let nextWeekdayRX = RX("^next (" + weekdays.joined(separator: "|") + ")" + partPattern + "$")
    private static let monthDayRX = RX("^" + monthPattern + #" (?:the )?(\d{1,2})(?:st|nd|rd|th)?"# + partPattern + "$")
    private static let dayMonthRX = RX(#"^(?:the )?(\d{1,2})(?:st|nd|rd|th)? (?:of )?"# + monthPattern + partPattern + "$")

    static func calendarDaySpec(_ text: String, now: Date, calendar: Calendar) -> DaySpec? {
        if let groups = dayAfterRX.match(text) {
            return DaySpec(offset: 2, part: groups[1], explicit: true, weekday: false)
        }
        if let groups = nextWeekdayRX.match(text), let name = groups[1] {
            return nextWeekday(name, part: groups[2], now: now, calendar: calendar)
        }
        if let groups = monthDayRX.match(text) {
            return monthDay(month: groups[1], day: groups[2], part: groups[3], now: now, calendar: calendar)
        }
        if let groups = dayMonthRX.match(text) {
            return monthDay(month: groups[2], day: groups[1], part: groups[3], now: now, calendar: calendar)
        }
        return nil
    }

    /// "next Friday" said on a Tuesday could mean either Friday, so only a weekday that lands in a
    /// later (Monday-first) week is taken; otherwise Leafy asks.
    private static func nextWeekday(_ name: String, part: String?, now: Date, calendar: Calendar) -> DaySpec? {
        guard let index = weekdays.firstIndex(of: name) else { return nil }
        let today = calendar.component(.weekday, from: now) - 1
        let ahead = (index - today + 7) % 7
        let offset = ahead == 0 ? 7 : ahead
        let leftThisWeek = (7 - today) % 7
        guard offset > leftThisWeek else { return nil }
        // `weekday` stays false: the date is fixed and needs a time to count (see `parseMoment`).
        return DaySpec(offset: offset, part: part, explicit: true, weekday: false, needsClock: true)
    }

    private static func monthDay(month: String?, day: String?, part: String?, now: Date, calendar: Calendar) -> DaySpec? {
        guard let month, let number = day.flatMap({ Int($0) }),
              let index = monthNames.firstIndex(where: { $0.hasPrefix(String(month.prefix(3))) }) else { return nil }
        let start = calendar.startOfDay(for: now)
        let year = calendar.component(.year, from: now)
        for candidateYear in [year, year + 1] {
            let parts = DateComponents(year: candidateYear, month: index + 1, day: number)
            guard let date = calendar.date(from: parts),
                  calendar.component(.day, from: date) == number else { return nil }
            guard date >= start, let offset = calendar.dateComponents([.day], from: start, to: date).day else { continue }
            guard offset <= furthestRolloverDays else { return nil }
            return DaySpec(offset: offset, part: part, explicit: true, weekday: false)
        }
        return nil
    }

    private static let unresolvedRX = RX(
        #"\b(?:tomorrow|tonight|day after|weekend|next (?:week|month|year)|(?:mon|tues|wednes|thurs|fri|satur|sun)day"#
            + #"|(?:in|after) (?:\w+ ){0,3}(?:days?|weeks?|months?|years?)|on the \d{1,2}(?:st|nd|rd|th)"#
            + #"|january|february|april|june|july|august|september|october|november|december"#
            + #"|(?:march|may) (?:the )?\d{1,2}|\d{1,2}(?:st|nd|rd|th)? (?:of )?(?:march|may)"#
            + #"|(?:jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec) \d{1,2})\b|\bnext$"#,
        caseInsensitive: true)

    /// The text still names a day Leafy did not turn into a date.
    public static func hasDateWords(_ text: String) -> Bool {
        unresolvedRX.test(text.lowercased())
    }

    /// "on January 5th to get bloodwork at 8" / "tomorrow to call at 5": the day comes first and the
    /// time comes later.
    static func extractSplitWhen(_ words: [String], now: Date, calendar: Calendar) -> WhenMatch? {
        for count in stride(from: min(5, words.count - 1), through: 1, by: -1) {
            let head = words[..<count].joined(separator: " ").lowercased()
            guard parseDay(head, now: now, calendar: calendar)?.explicit == true else { continue }
            let tail = Array(words[count...])
            for start in tail.indices.dropFirst() where tail[start].lowercased() == "at" {
                let phrase = head + " " + tail[start...].joined(separator: " ")
                if let at = parseMoment(phrase, now: now, calendar: calendar) {
                    return WhenMatch(at: at, rest: tail[..<start].joined(separator: " "))
                }
            }
        }
        return nil
    }
}
