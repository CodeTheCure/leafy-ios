import Foundation

/// Leafy's mood and one short line for Today and the widgets, chosen from real events.
public struct LeafyCue: Hashable, Sendable {
    public var mood: LeafyMood
    public var line: String

    public init(mood: LeafyMood, line: String) {
        self.mood = mood
        self.line = line
    }

    public struct Context: Sendable {
        public var now: Date
        public var name: String
        public var sleepAtNight: Bool
        public var dueDoses: Int
        public var takenToday: Int
        public var scheduledToday: Int
        /// Highest severity logged in the last 6 hours, if any.
        public var recentSeverity: Int?
        public var appointmentToday: Appointment?

        public init(now: Date = Date(), name: String = "", sleepAtNight: Bool = true, dueDoses: Int = 0,
                    takenToday: Int = 0, scheduledToday: Int = 0, recentSeverity: Int? = nil,
                    appointmentToday: Appointment? = nil) {
            self.now = now
            self.name = name
            self.sleepAtNight = sleepAtNight
            self.dueDoses = dueDoses
            self.takenToday = takenToday
            self.scheduledToday = scheduledToday
            self.recentSeverity = recentSeverity
            self.appointmentToday = appointmentToday
        }
    }

    /// Night is 22:00–05:59.
    public static func isNight(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 22 || hour < 6
    }

    public static func greeting(for date: Date, name: String, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        let part: String
        switch hour {
        case 5..<12: part = "Good morning"
        case 12..<17: part = "Good afternoon"
        case 17..<22: part = "Good evening"
        default: part = "Hello"
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? part : "\(part), \(trimmed)"
    }

    public static func pick(_ context: Context, calendar: Calendar = .current) -> LeafyCue {
        if context.sleepAtNight && isNight(context.now, calendar: calendar) && context.dueDoses == 0 {
            return LeafyCue(mood: .sleeping, line: "It's late. Rest is good for you.")
        }
        if let severity = context.recentSeverity, severity >= 7 {
            return LeafyCue(mood: .caring, line: "That sounded hard. If it gets worse, call your care team.")
        }
        if context.dueDoses > 0 {
            let line = context.dueDoses == 1 ? "One dose is due." : "\(context.dueDoses) doses are due."
            return LeafyCue(mood: .notify, line: line)
        }
        if let appointment = context.appointmentToday {
            let time = appointment.startsAt.formatted(date: .omitted, time: .shortened)
            return LeafyCue(mood: .thinking, line: "\(appointment.title) today at \(time).")
        }
        if context.scheduledToday > 0 && context.takenToday >= context.scheduledToday {
            return LeafyCue(mood: .success, line: "All of today's doses are logged.")
        }
        return LeafyCue(mood: .idle, line: "I'm here when you need me.")
    }
}
