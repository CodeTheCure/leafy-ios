import Foundation
import LeafyCore
import Testing

@Suite("Medication history: when a medicine was added and stopped")
struct CoreDoseHistoryTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func med(times: [String] = ["08:00", "20:00"], startedOn: String? = nil, createdAt: Date,
                     stoppedAt: Date? = nil) -> Medication {
        Medication(id: "med", name: "Ondansetron", dose: "8 mg", schedule: MedicationSchedule(times: times),
                   active: stoppedAt == nil, startedOn: startedOn, createdAt: createdAt, updatedAt: stoppedAt)
    }

    private func times(_ medication: Medication, day: Int) -> [Date] {
        DoseSchedule.times(for: medication, on: at(day, 12), calendar: calendar)
    }

    @Test func nothingIsDueBeforeTheMedicineWasAdded() {
        let added = med(createdAt: at(26, 14))
        #expect(times(added, day: 25).isEmpty)
        #expect(times(added, day: 26) == [at(26, 20)])
    }

    @Test func aStartDateCountsEvenBeforeTheMedicineWasAdded() {
        let added = med(startedOn: "2026-11-24", createdAt: at(26, 14))
        #expect(times(added, day: 23).isEmpty)
        #expect(times(added, day: 24) == [at(24, 8), at(24, 20)])
    }

    @Test func aStoppedMedicineKeepsItsHistoryUpToTheStop() {
        let stopped = med(createdAt: at(20, 7), stoppedAt: at(25, 12))
        #expect(times(stopped, day: 24) == [at(24, 8), at(24, 20)])
        #expect(times(stopped, day: 25) == [at(25, 8)])
        #expect(times(stopped, day: 26).isEmpty)
        let day = Adherence.day(at(24, 12), medications: [stopped], logs: [], now: at(26, 12), calendar: calendar)
        #expect(day.scheduled == 2)
    }

    @Test func aStoppedMedicineIsNeverDue() {
        let stopped = med(createdAt: at(20, 7), stoppedAt: at(25, 8, 30))
        let doses = DoseSchedule.doses(on: at(25, 9), medications: [stopped], logs: [], now: at(25, 9), calendar: calendar)
        #expect(doses.isEmpty)
        #expect(DoseSchedule.next(from: at(25, 9), medications: [stopped], logs: [], calendar: calendar) == nil)
    }

    @Test func lastNightsDoseIsStillDueJustAfterMidnight() {
        let late = med(times: ["23:00"], createdAt: at(1, 8))
        let open = DoseSchedule.upcoming(from: at(26, 0, 30), medications: [late], logs: [], calendar: calendar)
        #expect(open.first?.scheduledFor == at(25, 23))
        #expect(open.first?.state == .due)
        let after = DoseSchedule.upcoming(from: at(26, 1, 30), medications: [late], logs: [], calendar: calendar)
        #expect(after.first?.scheduledFor == at(26, 23))
    }
}
