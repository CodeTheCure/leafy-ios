import Foundation
import LeafyCore
import Testing

@Suite("Medication schedule and adherence")
struct CoreDoseScheduleTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private var med: Medication {
        Medication(id: "med", name: "Ondansetron", dose: "8 mg",
                   schedule: MedicationSchedule(times: ["20:00", "08:00"]), createdAt: at(1, 8))
    }

    @Test func timesAreSortedLocalTimes() {
        let times = DoseSchedule.times(for: med, on: at(26, 12), calendar: calendar)
        #expect(times == [at(26, 8), at(26, 20)])
    }

    @Test func weekdayScheduleSkipsOtherDays() {
        var weekly = med
        weekly.schedule.days = .weekdays([1]) // Mondays; 2026-11-26 is a Thursday
        #expect(DoseSchedule.times(for: weekly, on: at(26, 12), calendar: calendar).isEmpty)
        #expect(DoseSchedule.times(for: weekly, on: at(23, 12), calendar: calendar).count == 2)
    }

    @Test func startedOnAndInactiveAreRespected() {
        var later = med
        later.startedOn = "2026-11-27"
        #expect(DoseSchedule.times(for: later, on: at(26, 12), calendar: calendar).isEmpty)
        var stopped = med
        stopped.active = false
        #expect(DoseSchedule.times(for: stopped, on: at(26, 12), calendar: calendar).isEmpty)
    }

    @Test func statesFollowTheClockAndLogs() {
        let now = at(26, 9)
        let taken = DoseLog(medicationId: "med", scheduledFor: at(26, 8), takenAt: at(26, 8, 5), createdAt: at(26, 8, 5))
        let doses = DoseSchedule.doses(on: now, medications: [med], logs: [taken], now: now, calendar: calendar)
        #expect(doses.map(\.state) == [.taken, .upcoming])
        let late = DoseSchedule.doses(on: now, medications: [med], logs: [], now: at(26, 11), calendar: calendar)
        #expect(late.first?.state == .notLogged)
        let due = DoseSchedule.doses(on: now, medications: [med], logs: [], now: at(26, 7, 30), calendar: calendar)
        #expect(due.first?.state == .due)
    }

    @Test func looseLogsMatchTheNearestDose() {
        let log = DoseLog(medicationId: "med", scheduledFor: nil, takenAt: at(26, 19, 10), createdAt: at(26, 19, 10))
        let doses = DoseSchedule.doses(on: at(26, 12), medications: [med], logs: [log], now: at(26, 21), calendar: calendar)
        #expect(doses.last?.state == .taken)
        #expect(doses.first?.state == .notLogged)
    }

    @Test func nextDoseLooksIntoTomorrow() {
        let next = DoseSchedule.next(from: at(26, 22, 30), medications: [med], logs: [
            DoseLog(medicationId: "med", scheduledFor: at(26, 20), takenAt: at(26, 20), createdAt: at(26, 20)),
        ], calendar: calendar)
        #expect(next?.scheduledFor == at(27, 8))
    }

    @Test func weekAdherenceCountsOnlyPastDoses() {
        let logs = [
            DoseLog(medicationId: "med", scheduledFor: at(25, 8), takenAt: at(25, 8), createdAt: at(25, 8)),
            DoseLog(medicationId: "med", scheduledFor: at(25, 20), takenAt: nil, status: .skipped, createdAt: at(25, 20)),
            DoseLog(medicationId: "med", scheduledFor: at(26, 8), takenAt: at(26, 8), createdAt: at(26, 8)),
        ]
        let week = Adherence.week(ending: at(26, 12), medications: [med], logs: logs, now: at(26, 12), calendar: calendar)
        #expect(week.count == 7)
        #expect(week.last?.scheduled == 1)
        #expect(week.last?.taken == 1)
        #expect(week[5].taken == 1)
        #expect(week[5].skipped == 1)
        #expect(Adherence.overall(week).map { $0 > 0 && $0 < 1 } == true)
    }
}
