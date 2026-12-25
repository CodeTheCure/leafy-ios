import Foundation
import LeafyCore
import Testing

/// A dose that was taken must not look untaken because the clock or the schedule changed since.
@Suite("Doses after a change of time zone or schedule")
struct CoreDoseTravelTests {
    private let newYork = CoreDoseTravelTests.calendar("America/New_York")

    private static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func medication(_ times: [String]) -> Medication {
        Medication(id: "med", name: "Ondansetron", dose: "8 mg", schedule: MedicationSchedule(times: times),
                   createdAt: at(1, 0, in: newYork))
    }

    private func log(_ date: Date) -> DoseLog {
        DoseLog(medicationId: "med", scheduledFor: date, takenAt: date, createdAt: date)
    }

    private func states(_ medication: Medication, _ logs: [DoseLog], day: Date, now: Date,
                        in calendar: Calendar) -> [ScheduledDose.State] {
        DoseSchedule.doses(on: day, medications: [medication], logs: logs, now: now, calendar: calendar).map(\.state)
    }

    @Test(arguments: ["America/Chicago", "America/Los_Angeles", "Europe/London"])
    func theMorningDoseStaysTakenAfterAFlight(zone: String) {
        let there = Self.calendar(zone)
        let taken = log(at(10, 8, in: newYork))
        let now = at(10, 14, in: there)
        #expect(states(medication(["08:00", "20:00"]), [taken], day: now, now: now, in: there) == [.taken, .upcoming])
        #expect(DoseSchedule.isLogged(medication(["08:00", "20:00"]), scheduledFor: at(10, 8, in: there), logs: [taken],
                                      calendar: there))
    }

    @Test func eachMovedLogCountsForOneDoseOnly() {
        let there = Self.calendar("America/Los_Angeles")
        let taken = log(at(10, 20, in: newYork))
        let med = medication(["08:00", "20:00"])
        #expect(states(med, [taken], day: at(10, 12, in: there), now: at(10, 23, in: there), in: there) == [.notLogged, .taken])
        #expect(states(med, [taken], day: at(11, 12, in: there), now: at(11, 9, in: there), in: there) == [.due, .upcoming])
    }

    @Test func aLogForAnotherDoseOnTheScheduleIsNeverBorrowed() {
        // 10:00 was taken and 08:00 wasn't: 08:00 must not turn into "taken".
        let med = medication(["08:00", "10:00"])
        let now = at(10, 10, 30, in: newYork)
        #expect(states(med, [log(at(10, 10, in: newYork))], day: now, now: now, in: newYork) == [.notLogged, .taken])
        // Nor yesterday's late dose for one just after midnight.
        let late = medication(["01:00", "23:00"])
        #expect(states(late, [log(at(9, 23, in: newYork))], day: at(10, 12, in: newYork), now: at(10, 1, in: newYork),
                       in: newYork) == [.due, .upcoming])
    }

    @Test func changingTheTimeKeepsTodaysDoseTaken() {
        let now = at(10, 9, in: newYork)
        #expect(states(medication(["09:30"]), [log(at(10, 8, in: newYork))], day: now, now: now, in: newYork) == [.taken])
        // Half a day or more away is a different dose.
        #expect(states(medication(["20:00"]), [log(at(10, 8, in: newYork))], day: now, now: now, in: newYork) == [.upcoming])
    }

    /// A schedule edited after the dose was taken: only a time close to the old one is the same dose.
    private func edited(_ times: [String], at date: Date) -> Medication {
        var medication = medication(times)
        medication.updatedAt = date
        return medication
    }

    @Test func aSmallEditKeepsTheDoseTaken() {
        let now = at(10, 9, in: newYork)
        let med = edited(["09:30"], at: at(10, 8, 45, in: newYork))
        #expect(states(med, [log(at(10, 8, in: newYork))], day: now, now: now, in: newYork) == [.taken])
    }

    @Test func movingANightDoseToTheMorningLeavesTodaysDoseOpen() {
        let now = at(10, 7, 30, in: newYork)
        let med = edited(["08:00"], at: at(10, 7, in: newYork))
        #expect(states(med, [log(at(9, 22, in: newYork))], day: now, now: now, in: newYork) == [.due])
        #expect(!DoseSchedule.isLogged(med, scheduledFor: at(10, 8, in: newYork), logs: [log(at(9, 22, in: newYork))],
                                       calendar: newYork))
    }

    @Test func removingTheMorningDoseLeavesTonightsOpen() {
        let now = at(10, 12, in: newYork)
        let med = edited(["20:00"], at: at(10, 11, in: newYork))
        #expect(states(med, [log(at(10, 9, in: newYork))], day: now, now: now, in: newYork) == [.upcoming])
    }

    @Test func anExtraDoseDoesNotCountForOneThatIsHoursAway() {
        let med = medication(["08:00", "20:00"])
        func extra(_ date: Date) -> DoseLog { DoseLog(medicationId: "med", scheduledFor: nil, takenAt: date, createdAt: date) }
        let morning = log(at(10, 8, in: newYork))
        let afternoon = at(10, 17, 30, in: newYork)
        #expect(states(med, [morning, extra(afternoon)], day: afternoon, now: afternoon, in: newYork) == [.taken, .upcoming])
        // Inside the hour before a dose, or in the hours after a late one, it is that dose.
        let evening = at(10, 19, 15, in: newYork)
        #expect(states(med, [morning, extra(evening)], day: evening, now: evening, in: newYork) == [.taken, .taken])
        let late = at(10, 10, 30, in: newYork)
        #expect(states(med, [extra(late)], day: late, now: late, in: newYork) == [.taken, .upcoming])
    }

    @Test func aReminderFromBeforeTheFlightIsForADoseLoggedSince() {
        let there = Self.calendar("America/Los_Angeles")
        let med = medication(["08:00", "20:00"])
        #expect(DoseSchedule.isLogged(med, scheduledFor: at(10, 8, in: newYork), logs: [log(at(10, 8, in: there))],
                                      calendar: there))
        #expect(!DoseSchedule.isLogged(med, scheduledFor: at(10, 8, in: newYork), logs: [log(at(9, 8, in: there))],
                                       calendar: there))
    }

    @Test func aDoseTakenJustBeforeStoppingIsNotMovedToAMissedOne() {
        var stopped = medication(["08:00", "14:00"])
        stopped.active = false
        stopped.updatedAt = at(10, 13, 30, in: newYork)
        let taken = log(at(10, 14, in: newYork))
        #expect(states(stopped, [taken], day: at(10, 12, in: newYork), now: at(10, 18, in: newYork), in: newYork) == [.notLogged])
    }
}
