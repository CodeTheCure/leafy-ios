import Foundation
@testable import LeafyCore
import Testing

@Suite("Reminders — repeating")
struct CoreReminderRepeatTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func oneOffFinishes() {
        let once = Reminder(text: "Call", dueAt: at(12, 22, 9))
        let done = once.markedDone(at: at(12, 22, 9, 5), calendar: calendar)
        #expect(done.status == .fired && done.dueAt == once.dueAt && done.firedAt == at(12, 22, 9, 5))
    }

    @Test(arguments: [(ReminderRepeat.daily, 1), (.weekly, 7)])
    func dayBasedRepeatsKeepTheirClockTime(rule: ReminderRepeat, days: Int) {
        let reminder = Reminder(text: "Pills", dueAt: at(12, 1, 9), repeatRule: rule)
        let done = reminder.markedDone(at: at(12, 1, 9, 5), calendar: calendar)
        #expect(done.status == .scheduled)
        #expect(done.dueAt == at(12, 1 + days, 9))
    }

    @Test func weeklyCatchesUpAfterALongGap() {
        let reminder = Reminder(text: "Weigh in", dueAt: at(12, 1, 9), repeatRule: .weekly)
        #expect(reminder.nextDue(after: at(12, 20, 12), calendar: calendar) == at(12, 22, 9))
        #expect(reminder.nextDue(after: at(12, 22, 9), calendar: calendar) == at(12, 29, 9))
    }

    @Test func everyFewHoursStepsFromTheFirstTime() {
        let reminder = Reminder(text: "Drink water", dueAt: at(12, 22, 8), repeatRule: .hours, everyHours: 8)
        #expect(reminder.nextDue(after: at(12, 22, 8), calendar: calendar) == at(12, 22, 16))
        #expect(reminder.nextDue(after: at(12, 23, 1), calendar: calendar) == at(12, 23, 8))
    }

    @Test func markingDoneEarlySkipsThatTime() {
        let reminder = Reminder(text: "Walk", dueAt: at(12, 22, 15), repeatRule: .daily)
        #expect(reminder.markedDone(at: at(12, 22, 10), calendar: calendar).dueAt == at(12, 23, 15))
    }

    @Test func dailyStaysAtNineAcrossDaylightSaving() {
        // Clocks go forward in New York on 8 March 2026.
        let reminder = Reminder(text: "Pills", dueAt: at(3, 7, 9), repeatRule: .daily)
        #expect(reminder.nextDue(after: at(3, 7, 9), calendar: calendar) == at(3, 8, 9))
        #expect(reminder.nextDue(after: at(3, 8, 9), calendar: calendar) == at(3, 9, 9))
    }

    @Test func hourlyWithoutAnIntervalDoesNotRepeat() {
        #expect(!Reminder(text: "x", dueAt: at(12, 22, 8), repeatRule: .hours).isRepeating)
        #expect(!Reminder(text: "x", dueAt: at(12, 22, 8), repeatRule: .hours, everyHours: 0).isRepeating)
        #expect(!Reminder(text: "x", dueAt: at(12, 22, 8), repeatRule: "monthly").isRepeating)
    }

    @Test func everyHoursIsLeftOutUnlessSet() throws {
        let plain = try JSONEncoder().encode(Reminder(text: "x", dueAt: at(12, 22, 8)))
        #expect(!String(decoding: plain, as: UTF8.self).contains("everyHours"))
        let hourly = try JSONEncoder().encode(Reminder(text: "x", dueAt: at(12, 22, 8), repeatRule: .hours, everyHours: 6))
        #expect(String(decoding: hourly, as: UTF8.self).contains("\"everyHours\":6"))
    }
}
