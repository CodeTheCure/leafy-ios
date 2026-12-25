import Foundation
@testable import Leafy
import LeafyCore
import Testing

private let calendar = Calendar.current

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func medication(_ times: [String], active: Bool = true, updatedAt: Date? = nil) -> Medication {
    Medication(id: "med", name: "Ondansetron", dose: "8 mg", schedule: MedicationSchedule(times: times),
               active: active, createdAt: at(1, 8), updatedAt: updatedAt)
}

private func digest(_ medications: [Medication], now: Date) -> TodayDigest {
    TodayDigest.make(medications: medications, doseLogs: [], symptoms: [], appointments: [], reminders: [], now: now)
}

@Suite("Screens: doses on Today, in history and on widgets")
struct ScreensDoseTests {
    @Test func todayKeepsMissedDosesWithAWayToMarkThem() throws {
        let today = digest([medication(["08:00", "20:00"])], now: at(26, 14))
        #expect(today.missedDoses.map(\.scheduledFor) == [at(26, 8)])
        #expect(today.doseRows.first?.state == .notLogged)
        #expect(today.canLog(try #require(today.missedDoses.first)))
        #expect(today.nextThing == .dose(today.missedDoses[0]))
    }

    @Test func todayShowsLastNightsDoseWhileItIsDue() throws {
        let night = digest([medication(["23:00"])], now: at(26, 0, 30))
        let dose = try #require(night.doseRows.first)
        #expect(dose.scheduledFor == at(25, 23))
        #expect(night.canLog(dose))
    }

    @Test func theCalmCardNeverOffersADoseThatIsNotDue() throws {
        let afternoon = digest([medication(["20:00"])], now: at(26, 14))
        let tonight = try #require(afternoon.doseRows.first)
        #expect(afternoon.canLog(tonight))
        #expect(!afternoon.canLogAsNext(tonight))
        let evening = digest([medication(["20:00"])], now: at(26, 19, 30))
        #expect(evening.canLogAsNext(try #require(evening.doseRows.first)))
    }

    @Test @MainActor func aDoseLoggedElsewhereIsNotLoggedAgain() throws {
        let store = LeafyStore(inMemory: true)
        let med = medication(["08:00", "20:00"])
        store.save(med)
        #expect(MedicationDoseActions.log(med, scheduledFor: at(26, 8), status: .taken, store: store) != nil)
        #expect(MedicationDoseActions.log(med, scheduledFor: at(26, 8), status: .taken, store: store) == nil)
        #expect(store.doseLogs.count == 1)
    }

    @Test @MainActor func undoStaysWhenItCouldNotBeUndone() throws {
        let store = LeafyStore(inMemory: true)
        let med = medication(["08:00"])
        store.save(med)
        let undo = try #require(MedicationDoseActions.log(med, scheduledFor: at(26, 8), status: .taken, store: store))
        store.onFailure = { _ in }
        store.willSave = { throw CocoaError(.fileWriteOutOfSpace) }
        #expect(MedicationDoseActions.undo(undo, store: store) == undo)
        store.willSave = {}
        #expect(MedicationDoseActions.undo(undo, store: store) == nil)
        #expect(store.doseLogs.isEmpty)
    }

    @Test func aStoppedMedicineIsNotOnToday() {
        let stopped = medication(["08:00"], active: false, updatedAt: at(26, 12))
        #expect(digest([stopped], now: at(26, 14)).doseRows.isEmpty)
    }

    @Test func theWidgetKeepsLastNightsDueDose() {
        let snapshot = WidgetSnapshot.make(name: "", medications: [medication(["23:00"])], doseLogs: [], reminders: [],
                                           appointments: [], symptomLogs: [], sleepAtNight: false, now: at(26, 0, 30))
        #expect(snapshot.nextDose?.scheduledFor == at(25, 23))
    }

    @Test func theVisitSummaryKeepsAStoppedMedicinesDoses() {
        let stopped = medication(["08:00"], active: false, updatedAt: at(24, 12))
        let summary = VisitSummary.make(name: "", medications: [stopped], doseLogs: [], symptoms: [], appointments: [],
                                        now: at(26, 14))
        #expect(summary.medications.first?.notLogged == 12)
        #expect(summary.medications.first?.isActive == false)
    }

    @Test func editingAStoppedMedicineKeepsWhenItStopped() {
        let stopped = medication(["08:00"], active: false, updatedAt: at(24, 12))
        #expect(MedicationInsights.editStamp(previous: stopped, isActive: false, now: at(26, 9)) == at(24, 12))
        #expect(MedicationInsights.editStamp(previous: stopped, isActive: true, now: at(26, 9)) == at(26, 9))
        #expect(MedicationInsights.editStamp(previous: medication(["08:00"]), isActive: false, now: at(26, 9)) == at(26, 9))
    }
}
