import Foundation
import LeafyAssistantKit
import LeafyCore

/// Fixed clock for every test: Thursday 26 November 2026, 10:00 in New York.
enum Fixture {
    static let zone = TimeZone(identifier: "America/New_York")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    static let now = date(2026, 11, 26, 10, 0)

    /// "2026-11-26 20:00" in New York time, for readable expectations.
    static func local(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = zone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    static let medications = [
        RouterMedication(id: "m1", name: "Ondansetron"),
        RouterMedication(id: "m2", name: "Dexamethasone"),
        RouterMedication(id: "m3", name: "Vitamin D"),
    ]

    static var context: RouterContext {
        RouterContext.with(medications: medications, now: now, calendar: calendar,
                           isKnownContact: { ["maya smith", "mom"].contains($0.lowercased()) })
    }
}
