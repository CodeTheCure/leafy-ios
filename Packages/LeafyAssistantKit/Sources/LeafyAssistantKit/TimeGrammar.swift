import Foundation

/// Small, deterministic time grammar for spoken reminders and timers — a port of Rivertide
/// `agent/time-grammar.ts`. Pure: `now` and the `Calendar` (time zone) are injected.
///
/// Durations: "10 minutes", "an hour and a half", "1 hour 30 minutes", "half an hour", "90 seconds".
/// Moments:   "in 20 minutes", "at 8", "at 8:30 pm", "tomorrow at 9", "tonight", "on friday at 3",
///            "this afternoon", "at noon". Ambiguous hours pick the sensible next occurrence.
public enum TimeGrammar {
    public struct Clock: Hashable, Sendable {
        public enum Meridiem: String, Hashable, Sendable { case am, pm }

        public var hour: Int
        public var minute: Int
        public var meridiem: Meridiem?

        public init(hour: Int, minute: Int, meridiem: Meridiem?) {
            self.hour = hour
            self.minute = minute
            self.meridiem = meridiem
        }

        /// Both 24-hour readings of the clock (one when AM/PM or a 24-hour value was said).
        public var candidateHours: [Int] {
            if meridiem != nil || hour > 12 || hour == 0 { return [TimeGrammar.to24(self, hint: nil)] }
            return [hour % 12, (hour % 12) + 12]
        }
    }

    public struct WhenMatch: Hashable, Sendable {
        public var at: Date
        /// The words left once the time phrase is removed (e.g. the reminder text).
        public var rest: String
    }

    // MARK: - Tables

    static let units: [String: Double] = [
        "hour": 60, "hours": 60, "hr": 60, "hrs": 60,
        "minute": 1, "minutes": 1, "min": 1, "mins": 1,
        "second": 1.0 / 60, "seconds": 1.0 / 60, "sec": 1.0 / 60, "secs": 1.0 / 60,
    ]
    static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
                       "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    static let tens: [String: Double] = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60,
                                         "seventy": 70, "eighty": 80, "ninety": 90]
    static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    static let dayPartHour: [String: Int] = ["morning": 9, "afternoon": 15, "evening": 18, "tonight": 20, "night": 20]

    // MARK: - Numbers

    private static let decimalRX = RX(#"^\d+(?:\.\d+)?$"#)
    private static let coupleRX = RX(#"^(?:a )?couple(?: of)?$"#)
    private static let fewRX = RX(#"^(?:a )?few$"#)

    /// "25", "2.5", "twenty five", "twenty-five", "a", "an", "a couple of" → number.
    public static func parseNumberWords(_ raw: String) -> Double? {
        let text = raw.trimmed.lowercased().replacingOccurrences(of: "-", with: " ").collapsedSpaces
        if decimalRX.test(text) { return Double(text) }
        if text == "a" || text == "an" { return 1 }
        if coupleRX.test(text) { return 2 }
        if fewRX.test(text) { return 3 }
        let words = text.split(separator: " ").map(String.init)
        if words.count == 1 {
            if let one = ones.firstIndex(of: words[0]) { return Double(one) }
            return tens[words[0]] ?? (words[0] == "hundred" ? 100 : nil)
        }
        if words.count == 2, let ten = tens[words[0]] {
            guard let unit = ones.firstIndex(of: words[1]), unit > 0, unit < 10 else { return nil }
            return ten + Double(unit)
        }
        if words.count == 2, words[1] == "hundred" {
            guard let unit = ones.firstIndex(of: words[0]), unit > 0 else { return nil }
            return Double(unit * 100)
        }
        return nil
    }

    // MARK: - Durations

    static let numberPattern = #"\d+(?:\.\d+)?|(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[\s-](?:one|two|three|four|five|six|seven|eight|nine))?|"#
        + ones.dropFirst().joined(separator: "|")
        + #"|an?|(?:a )?couple(?: of)?|(?:a )?few"#
    private static let durationPartRX = RX("(" + numberPattern + #")\s*(hours?|hrs?|minutes?|mins?|seconds?|secs?)\b(\s+and\s+a\s+half)?"#)
    private static let specialDurations: [(RX, Double)] = [
        (RX(#"\bhalf (?:an )?hour\b"#), 30),
        (RX(#"\b(?:a )?quarter (?:of an )?hour\b"#), 15),
        (RX(#"\bhalf (?:a )?minute\b"#), 0.5),
    ]
    private static let durationFillerRX = RX(#"\b(?:and|for|a|plus)\b|[,\s]"#)

    /// Total minutes of a spoken duration, or nil when the text is not purely a duration.
    public static func parseDurationMinutes(_ raw: String) -> Double? {
        var text = raw.trimmed.lowercased().collapsedSpaces
        var total = 0.0
        for (pattern, minutes) in specialDurations where pattern.test(text) {
            total += minutes
            text = pattern.replacingFirst(in: text, with: " ")
        }
        let leftover = durationPartRX.replacingAll(in: text) { groups in
            let amount = parseNumberWords(groups[1] ?? "") ?? 0
            let perUnit = units[groups[2] ?? ""] ?? 0
            total += (amount + (groups[3] != nil ? 0.5 : 0)) * perUnit
            return " "
        }
        if !durationFillerRX.replacingAll(in: leftover, with: "").isEmpty { return nil }
        return total > 0 ? (total * 1000).rounded() / 1000 : nil
    }

    // MARK: - Clock times

    private static let oclockRX = RX(#"o['’ ]?\s?clock"#)
    private static let halfPastRX = RX(#"^half past (\w+)$"#)
    private static let clockRX = RX(#"^(\d{1,2})(?:(?::|\s)(\d{2}))?(?:\s*oclock)?\s*(am|pm|a m|p m)?$"#)

    /// "8", "8:30", "8 30 pm", "8:30pm", "8 o'clock", "noon", "midnight", "half past 8", "20:15".
    public static func parseClock(_ raw: String) -> Clock? {
        var text = raw.trimmed.lowercased().replacingOccurrences(of: ".", with: "")
        text = oclockRX.replacingAll(in: text, with: "oclock").collapsedSpaces
        if text == "noon" || text == "midday" { return Clock(hour: 12, minute: 0, meridiem: .pm) }
        if text == "midnight" { return Clock(hour: 0, minute: 0, meridiem: .am) }
        if let halfPast = halfPastRX.match(text) {
            guard let value = parseNumberWords(halfPast[1] ?? ""), value == value.rounded(), (1...12).contains(Int(value)) else {
                return nil
            }
            return Clock(hour: Int(value), minute: 30, meridiem: nil)
        }
        guard let groups = clockRX.match(text), let hour = Int(groups[1] ?? "") else { return nil }
        let minute = groups[2].flatMap { Int($0) } ?? 0
        let meridiem: Clock.Meridiem? = groups[3].map { $0.hasPrefix("a") ? .am : .pm }
        if minute > 59 || hour > 23 { return nil }
        if meridiem != nil && (hour < 1 || hour > 12) { return nil }
        return Clock(hour: hour, minute: minute, meridiem: meridiem)
    }

    enum Hint { case am, pm, day }

    static func to24(_ clock: Clock, hint: Hint?) -> Int {
        let meridiem: Clock.Meridiem?
        if let said = clock.meridiem {
            meridiem = said
        } else if clock.hour > 12 || clock.hour == 0 {
            meridiem = nil
        } else {
            switch hint {
            case .day: meridiem = (clock.hour == 12 || clock.hour <= 6) ? .pm : .am
            case .am: meridiem = .am
            case .pm: meridiem = .pm
            case nil: meridiem = nil
            }
        }
        switch meridiem {
        case .am: return clock.hour % 12
        case .pm: return (clock.hour % 12) + 12
        case nil: return clock.hour
        }
    }

    static func atTime(_ base: Date, dayOffset: Int, hour: Int, minute: Int, calendar: Calendar) -> Date? {
        let start = calendar.startOfDay(for: base)
        guard let day = calendar.date(byAdding: .day, value: dayOffset, to: start) else { return nil }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
    }

    /// Next occurrence of an unqualified clock time ("at 8" → 8 AM or 8 PM, whichever comes first).
    static func nextOccurrence(_ clock: Clock, now: Date, calendar: Calendar) -> Date? {
        let candidates = [0, 1].flatMap { day in
            clock.candidateHours.compactMap { atTime(now, dayOffset: day, hour: $0, minute: clock.minute, calendar: calendar) }
        }
        return candidates.filter { $0 > now }.min()
    }

    /// The reading of `clock` nearest to `now` (yesterday, today or tomorrow) — for things that
    /// already happened, like "I took my 8 o'clock pills".
    public static func nearestOccurrence(of clock: Clock, to now: Date, calendar: Calendar) -> Date? {
        let candidates = [-1, 0, 1].flatMap { day in
            clock.candidateHours.compactMap { atTime(now, dayOffset: day, hour: $0, minute: clock.minute, calendar: calendar) }
        }
        return candidates.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }

    // MARK: - Days

    struct DaySpec: Equatable {
        var offset: Int
        var part: String?
        /// A day was actually said ("tomorrow", "friday", "tonight"…).
        var explicit: Bool
        /// Said as a weekday name: a time already past today means next week.
        var weekday: Bool
        /// The day alone is not enough ("next Tuesday"): a time must be said too.
        var needsClock: Bool = false

        static let implicit = DaySpec(offset: 0, part: nil, explicit: false, weekday: false)
    }

    private static let leadingOnRX = RX(#"^on "#)

    private static let thisPartRX = RX(#"^this (morning|afternoon|evening)$"#)
    private static let tomorrowRX = RX(#"^tomorrow(?: (morning|afternoon|evening|night))?$"#)
    private static let weekdayRX = RX("^(" + weekdays.joined(separator: "|") + #")(?: (morning|afternoon|evening|night))?$"#)

    /// "tomorrow", "tonight", "this afternoon", "on friday morning", "tomorrow night" → day spec.
    static func parseDay(_ raw: String, now: Date, calendar: Calendar) -> DaySpec? {
        let text = leadingOnRX.replacingFirst(in: raw.trimmed, with: "")
        if text.isEmpty { return .implicit }
        if let dated = calendarDaySpec(text, now: now, calendar: calendar) { return dated }
        if text == "today" { return DaySpec(offset: 0, part: nil, explicit: true, weekday: false) }
        if text == "tonight" { return DaySpec(offset: 0, part: "tonight", explicit: true, weekday: false) }
        if let thisPart = thisPartRX.match(text) {
            return DaySpec(offset: 0, part: thisPart[1], explicit: true, weekday: false)
        }
        if let tomorrow = tomorrowRX.match(text) {
            return DaySpec(offset: 1, part: tomorrow[1], explicit: true, weekday: false)
        }
        guard let weekday = weekdayRX.match(text), let name = weekday[1], let index = weekdays.firstIndex(of: name) else {
            return nil
        }
        let today = calendar.component(.weekday, from: now) - 1
        let offset = (index - today + 7) % 7
        return DaySpec(offset: offset, part: weekday[2], explicit: true, weekday: true)
    }

    static func resolve(_ day: DaySpec, clock: Clock?, now: Date, calendar: Calendar) -> Date? {
        guard day.explicit else { return clock.flatMap { nextOccurrence($0, now: now, calendar: calendar) } }
        if day.needsClock && clock == nil { return nil }
        let hint: Hint = day.part == "morning" ? .am : (day.part != nil ? .pm : .day)
        let hour = clock.map { to24($0, hint: hint) } ?? dayPartHour[day.part ?? "morning"] ?? 9
        let minute = clock?.minute ?? 0
        guard let date = atTime(now, dayOffset: day.offset, hour: hour, minute: minute, calendar: calendar) else { return nil }
        if date > now { return date }
        // Past: a weekday that is today means next week; "today"/"tonight"/"this …" in the past is invalid.
        return day.weekday ? atTime(now, dayOffset: day.offset + 7, hour: hour, minute: minute, calendar: calendar) : nil
    }

    private static let trailingDayRX = RX(#"^(.+?) (today|tonight|(?:the )?day after tomorrow|tomorrow(?: morning| afternoon| evening| night)?|this (?:morning|afternoon|evening)|next \w+day|(?:on )?(?:january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec) (?:the )?\d{1,2}(?:st|nd|rd|th)?|(?:on )?(?:the )?\d{1,2}(?:st|nd|rd|th)? of \w+|on \w+|\w+day)$"#)

    /// "8 tomorrow" / "8:30 pm tonight" → clock + day.
    static func clockWithTrailingDay(_ raw: String, now: Date, calendar: Calendar) -> (Clock, DaySpec)? {
        guard let groups = trailingDayRX.match(raw),
              let clock = parseClock(groups[1] ?? ""),
              let day = parseDay(groups[2] ?? "", now: now, calendar: calendar) else { return nil }
        return (clock, day)
    }

    // MARK: - Moments

    private static let endPunctuationRX = RX(#"[.,!?]+$"#)
    private static let relativeRX = RX(#"^(?:in|after) (.+)$"#)
    private static let atRX = RX(#"^(.*?)\s*\bat (.+)$"#)

    /// Parses a complete moment phrase ("in 20 minutes", "tomorrow at 9", "at 8:30 pm tonight").
    public static func parseMoment(_ raw: String, now: Date, calendar: Calendar = .current) -> Date? {
        let text = endPunctuationRX.replacingAll(in: raw.trimmed.lowercased(), with: "").collapsedSpaces
        if let relative = relativeRX.match(text) {
            guard let minutes = parseDurationMinutes(relative[1] ?? "") else { return nil }
            return now.addingTimeInterval(minutes * 60)
        }
        guard let at = atRX.match(text) else {
            guard let day = parseDay(text, now: now, calendar: calendar), day.explicit else { return nil }
            return resolve(day, clock: nil, now: now, calendar: calendar)
        }
        guard let day = parseDay(at[1] ?? "", now: now, calendar: calendar) else { return nil }
        if let clock = parseClock(at[2] ?? "") { return resolve(day, clock: clock, now: now, calendar: calendar) }
        if day.explicit { return nil }
        guard let trailing = clockWithTrailingDay(at[2] ?? "", now: now, calendar: calendar) else { return nil }
        return resolve(trailing.1, clock: trailing.0, now: now, calendar: calendar)
    }

    private static let leadingConnectorRX = RX(#"^(?:to|that|about)\s+"#, caseInsensitive: true)

    /// Finds a moment phrase at the end ("X at 8") or the start ("in 10 minutes to X") of the text.
    public static func extractWhen(_ raw: String, now: Date, calendar: Calendar = .current) -> WhenMatch? {
        let words = raw.trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count > 1,
              let found = extractSplitWhen(words, now: now, calendar: calendar)
                ?? extractWholeWhen(words, now: now, calendar: calendar),
              !hasDateWords(found.rest) else { return nil }
        return found
    }

    private static func extractWholeWhen(_ words: [String], now: Date, calendar: Calendar) -> WhenMatch? {
        for start in 1..<words.count {
            if let at = parseMoment(words[start...].joined(separator: " "), now: now, calendar: calendar) {
                return WhenMatch(at: at, rest: words[..<start].joined(separator: " "))
            }
        }
        for end in stride(from: words.count - 1, through: 1, by: -1) {
            if let at = parseMoment(words[..<end].joined(separator: " "), now: now, calendar: calendar) {
                let rest = leadingConnectorRX.replacingFirst(in: words[end...].joined(separator: " "), with: "")
                return WhenMatch(at: at, rest: rest)
            }
        }
        return nil
    }

    // MARK: - Spoken output helpers

    /// "HH:mm" (24-hour) for a clock, using `hint` when AM/PM was not said (default: as said).
    public static func clockString(_ clock: Clock, assumePM: Bool = false) -> String {
        let hour = to24(clock, hint: clock.meridiem == nil && assumePM ? .pm : nil)
        return String(format: "%02d:%02d", hour, clock.minute)
    }

    /// "10 minutes", "1 hour 30 minutes", "45 seconds".
    public static func spokenDuration(minutes: Double) -> String {
        let totalSeconds = Int((minutes * 60).rounded())
        let hours = totalSeconds / 3600
        let mins = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) \(hours == 1 ? "hour" : "hours")") }
        if mins > 0 { parts.append("\(mins) \(mins == 1 ? "minute" : "minutes")") }
        if secs > 0 { parts.append("\(secs) \(secs == 1 ? "second" : "seconds")") }
        return parts.isEmpty ? "0 minutes" : parts.joined(separator: " ")
    }
}
