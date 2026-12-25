import Foundation
@testable import Leafy
import LeafyCore
import SwiftUI
import Testing
import UIKit
import UserNotifications

/// A fixed midday in June (no DST change nearby) in the device's calendar.
private let calendar = Calendar.current

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
}

private let now = at(10, 12)

private func ondansetron() -> Medication {
    Medication(id: "med-ond", name: "Ondansetron", dose: "8 mg", form: "tablet",
               schedule: MedicationSchedule(times: ["08:00", "20:00"]), instructions: "For nausea. Take with water.",
               createdAt: at(1, 9))
}

@Suite("System surfaces — notification planner")
struct SystemSurfacesNotificationPlanTests {
    @Test func plansEverythingInTimeOrderWithStableIds() throws {
        let reminders = [
            Reminder(id: "water", text: "Drink a glass of water", dueAt: at(10, 15)),
            Reminder(id: "stretch", text: "Stretch", dueAt: at(9, 9), repeatRule: .daily),
            Reminder(id: "tea", kind: .timer, text: "Tea", dueAt: at(10, 12, 10)),
            Reminder(id: "old", text: "Already fired", dueAt: at(10, 13), status: .fired),
        ]
        let appointment = Appointment(id: "visit", title: "Oncology follow-up", provider: "Dr. Rao",
                                      location: "City Cancer Center", startsAt: at(12, 10, 30),
                                      questions: ["", "Is the tingling expected?"])
        let plan = NotificationPlan.build(reminders: reminders, medications: [ondansetron()], doseLogs: [],
                                          appointments: [appointment], now: now, calendar: calendar)

        #expect(plan.map(\.fireDate) == plan.map(\.fireDate).sorted())
        #expect(plan.first?.id == NotificationIds.timer("tea"))
        #expect(plan.first?.title == "Timer done")
        #expect(!plan.contains { $0.id == NotificationIds.reminder("old") })

        let doses = plan.filter { $0.kind == .dose }
        #expect(doses.map(\.fireDate) == [at(10, 20), at(11, 8)])
        #expect(doses.allSatisfy { $0.repeats == .daily })
        #expect(doses.first?.title == "Time for Ondansetron 8 mg")
        #expect(doses.first?.body == "For nausea. Take with water.")
        #expect(doses.first?.id == "leafy.dose.med-ond#20:00")
        #expect(doses.first?.userInfo[NotificationPlan.clockKey] == "20:00")

        let water = try #require(plan.first { $0.id == NotificationIds.reminder("water") })
        #expect(water.title == "Reminder: Drink a glass of water")
        #expect(water.repeatsDaily == false)

        let evening = try #require(plan.first { $0.id == NotificationIds.appointmentEvening("visit") })
        #expect(evening.fireDate == at(11, 19))
        #expect(evening.body == "A question to ask: Is the tingling expected?")
        let hour = try #require(plan.first { $0.id == NotificationIds.appointmentHour("visit") })
        #expect(hour.fireDate == at(12, 9, 30))

        let again = NotificationPlan.build(reminders: reminders, medications: [ondansetron()], doseLogs: [],
                                           appointments: [appointment], now: now, calendar: calendar)
        #expect(again.map(\.signature) == plan.map(\.signature))
    }

    @Test func dailyReminderRepeatsAtItsTimeOfDay() throws {
        let past = Reminder(id: "stretch", text: "Stretch", dueAt: at(9, 9), repeatRule: .daily)
        let plan = NotificationPlan.build(reminders: [past], medications: [], doseLogs: [], appointments: [],
                                          now: now, calendar: calendar)
        let item = try #require(plan.first)
        #expect(item.repeatsDaily)
        #expect(item.fireDate == at(11, 9))
        let request = NotificationScheduler.request(for: item, calendar: calendar)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.repeats)
        #expect(trigger.dateComponents.hour == 9 && trigger.dateComponents.minute == 0)
        #expect(trigger.dateComponents.day == nil)

        // First occurrence two days away: nothing earlier, and every weekday is still covered.
        let later = Reminder(id: "later", text: "Walk", dueAt: at(12, 9), repeatRule: .daily)
        let laterPlan = NotificationPlan.build(reminders: [later], medications: [], doseLogs: [], appointments: [],
                                               now: now, calendar: calendar)
        #expect(laterPlan.first?.fireDate == at(12, 9))
        #expect(laterPlan.count == 7)
        #expect(laterPlan.filter { $0.repeats == .weekly }.count == 6)
        #expect(laterPlan.last?.fireDate == at(18, 9))
        #expect(laterPlan.last?.repeats == NotificationRepeat.none)
        #expect(Set(laterPlan.map(\.id)).count == laterPlan.count)

        // The repeating request's fingerprint doesn't change as days pass.
        let tomorrow = NotificationPlan.build(reminders: [past], medications: [], doseLogs: [], appointments: [],
                                              now: at(11, 12), calendar: calendar)
        #expect(tomorrow.first?.signature == item.signature)
    }

    @Test func loggedAndSkippedDosesAreSkipped() {
        let logs = [
            DoseLog(medicationId: "med-ond", scheduledFor: at(10, 20), takenAt: at(10, 11, 50)),
            DoseLog(medicationId: "med-ond", scheduledFor: at(11, 8), takenAt: nil, status: .skipped),
        ]
        let plan = NotificationPlan.build(reminders: [], medications: [ondansetron()], doseLogs: logs, appointments: [],
                                          now: now, calendar: calendar)
        #expect(!plan.contains { $0.fireDate == at(10, 20) || $0.fireDate == at(11, 8) })
        // The other days still repeat by themselves, and the skipped weekdays come back next week.
        #expect(plan.filter { $0.repeats == .weekly }.count == 12)
        #expect(plan.filter { $0.repeats == .none }.map(\.fireDate) == [at(17, 20), at(18, 8)])
        #expect(plan.first?.fireDate == at(11, 20))

        var inactive = ondansetron()
        inactive.active = false
        #expect(NotificationPlan.build(reminders: [], medications: [inactive], doseLogs: [], appointments: [],
                                       now: now, calendar: calendar).isEmpty)
    }

    @Test func dosesWaitForTheStartDateAndFollowWeekdays() {
        var later = ondansetron()
        later.startedOn = "2026-06-20"
        let plan = NotificationPlan.build(reminders: [], medications: [later], doseLogs: [], appointments: [],
                                          now: now, calendar: calendar)
        #expect(plan.count == 14)
        #expect(plan.allSatisfy { $0.fireDate >= at(20, 0) && $0.repeats == .none })
        #expect(plan.last?.fireDate == at(26, 20))

        // June 10 2026 is a Wednesday (3 in the schedule's 0 = Sunday numbering).
        let weekly = Medication(id: "m", name: "Methotrexate", dose: "",
                                schedule: MedicationSchedule(times: ["09:00"], days: .weekdays([3])))
        let weeklyPlan = NotificationPlan.build(reminders: [], medications: [weekly], doseLogs: [], appointments: [],
                                                now: now, calendar: calendar)
        #expect(weeklyPlan.map(\.fireDate) == [at(17, 9)])
        #expect(weeklyPlan.first?.repeats == .weekly)
    }

    @Test func weeklyAndHourlyRemindersKeepComing() {
        let reminders = [
            Reminder(id: "weekly", text: "Labs", dueAt: at(9, 9), repeatRule: .weekly),
            Reminder(id: "hours", text: "Sip water", dueAt: at(10, 11), repeatRule: .hours, everyHours: 4),
        ]
        let plan = NotificationPlan.build(reminders: reminders, medications: [], doseLogs: [], appointments: [],
                                          now: now, calendar: calendar)
        let weekly = plan.filter { $0.id.hasPrefix(NotificationIds.reminder("weekly")) }
        #expect(weekly.map(\.fireDate) == [at(16, 9)])
        #expect(weekly.first?.repeats == .weekly)
        let hours = plan.filter { $0.id.hasPrefix(NotificationIds.reminder("hours")) }
        #expect(hours.count == NotificationPlan.hourlyLimit)
        #expect(hours.prefix(2).map(\.fireDate) == [at(10, 15), at(10, 19)])
        #expect(NotificationPlan.expiredReminders(reminders, now: now).isEmpty)
    }

    @Test func oneOffsKeepTheirMomentAndDosesFollowTheClock() throws {
        let plan = NotificationPlan.build(reminders: [Reminder(id: "r", text: "Call", dueAt: at(10, 15))],
                                          medications: [ondansetron()], doseLogs: [], appointments: [],
                                          now: now, calendar: calendar)
        let triggers = plan.map { NotificationScheduler.request(for: $0, calendar: calendar).trigger }
        let components = triggers.compactMap { ($0 as? UNCalendarNotificationTrigger)?.dateComponents }
        #expect(components.first?.timeZone == calendar.timeZone)
        #expect(components.last?.timeZone == nil)
    }

    @Test func takenOnARepeatingReminderMeansThatDaysDose() {
        let info: [AnyHashable: Any] = [NotificationIds.Info.kind: "dose", NotificationIds.Info.medicationId: "med-ond",
                                        NotificationPlan.clockKey: "20:00"]
        #expect(NotificationResponseAction.decode(actionId: NotificationIds.Action.taken,
                                                  categoryId: NotificationIds.Category.dose, userInfo: info,
                                                  deliveredAt: at(10, 20))
                == .markDoseTaken(medicationId: "med-ond", scheduledFor: at(10, 20)))
        // Delivered late, once the iPhone was on again.
        #expect(NotificationScheduler.scheduledDose(info, deliveredAt: at(11, 7, 7), calendar: calendar) == at(10, 20))
    }

    @Test func takenAfterAFlightMeansTheDoseThatWasDueWhenItRang() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        var losAngeles = newYork
        losAngeles.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let info: [AnyHashable: Any] = [NotificationIds.Info.medicationId: "med-ond", NotificationPlan.clockKey: "08:00"]
        let rang = try #require(newYork.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 8)))
        #expect(NotificationScheduler.scheduledDose(info, deliveredAt: rang.addingTimeInterval(2), calendar: losAngeles)
                == rang)
    }

    @Test @MainActor func aSnoozeEndsWhenTheMedicineIsStoppedOrDeleted() throws {
        let store = LeafyStore(inMemory: true)
        store.save(ondansetron())
        let content = UNMutableNotificationContent()
        content.userInfo = [NotificationIds.Info.medicationId: "med-ond",
                            NotificationIds.Info.scheduledFor: String(LeafyDates.epochMillis(at(10, 20)))]
        let snooze = UNNotificationRequest(identifier: NotificationIds.snoozePrefix + "x", content: content, trigger: nil)
        #expect(!NotificationScheduler.shared.isObsoleteSnooze(snooze, store: store))
        var stopped = ondansetron()
        stopped.active = false
        store.save(stopped)
        #expect(NotificationScheduler.shared.isObsoleteSnooze(snooze, store: store))
    }

    @Test func capsAtSixtyKeepingTheSoonest() {
        let medications = (0..<70).map { index in
            Medication(id: "m\(index)", name: "Med \(index)", dose: "", schedule: MedicationSchedule(
                times: [String(format: "%02d:%02d", 13 + index % 8, index % 60)]), createdAt: at(1, 9))
        }
        let soon = Reminder(id: "soon", text: "Soon", dueAt: at(10, 12, 5))
        let plan = NotificationPlan.build(reminders: [soon], medications: medications, doseLogs: [], appointments: [],
                                          now: now, calendar: calendar)
        #expect(plan.count == NotificationPlan.cap)
        #expect(plan.first?.id == NotificationIds.reminder("soon"))
        #expect(plan.map(\.fireDate) == plan.map(\.fireDate).sorted())
        #expect(Set(plan.map(\.id)).count == plan.count)
    }

    @Test func expiredOneOffRemindersAreFoundButDailyOnesAreNot() {
        let reminders = [
            Reminder(id: "past", text: "Past", dueAt: at(10, 11)),
            Reminder(id: "pastTimer", kind: .timer, text: "Tea", dueAt: at(10, 11, 30)),
            Reminder(id: "daily", text: "Daily", dueAt: at(9, 9), repeatRule: .daily),
            Reminder(id: "future", text: "Future", dueAt: at(10, 13)),
            Reminder(id: "fired", text: "Fired", dueAt: at(10, 10), status: .fired),
        ]
        #expect(NotificationPlan.expiredReminders(reminders, now: now).map(\.id) == ["past", "pastTimer"])
    }

    @Test func snoozeIdentifiersAreStable() {
        let dose = NotificationIds.dose(medicationId: "med-ond", scheduledFor: at(10, 20))
        let snooze = NotificationIds.snooze(of: dose)
        #expect(snooze.hasPrefix(NotificationIds.snoozePrefix))
        #expect(NotificationIds.snooze(of: snooze) == snooze)
        #expect(snooze != dose)

        let content = UNMutableNotificationContent()
        content.title = "Time for Ondansetron 8 mg"
        content.categoryIdentifier = NotificationIds.Category.dose
        content.userInfo = [NotificationIds.Info.medicationId: "med-ond", NotificationIds.Info.signature: "x"]
        let original = UNNotificationRequest(identifier: dose, content: content, trigger: nil)
        let request = NotificationScheduler.snoozeRequest(for: original)
        #expect(request.identifier == snooze)
        #expect(request.content.title == content.title)
        #expect(request.content.categoryIdentifier == NotificationIds.Category.dose)
        #expect(request.content.userInfo[NotificationIds.Info.snoozed] as? String == "true")
        #expect(request.content.userInfo[NotificationIds.Info.signature] == nil)
        #expect((request.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == NotificationPlan.snoozeInterval)
    }

    @Test func responsesRouteToTheRightAction() {
        let doseInfo: [AnyHashable: Any] = [
            NotificationIds.Info.kind: "dose", NotificationIds.Info.medicationId: "med-ond",
            NotificationIds.Info.scheduledFor: String(LeafyDates.epochMillis(at(10, 20))),
        ]
        #expect(NotificationResponseAction.decode(actionId: NotificationIds.Action.taken,
                                                  categoryId: NotificationIds.Category.dose, userInfo: doseInfo)
                == .markDoseTaken(medicationId: "med-ond", scheduledFor: at(10, 20)))
        #expect(NotificationResponseAction.decode(actionId: UNNotificationDefaultActionIdentifier,
                                                  categoryId: NotificationIds.Category.dose, userInfo: doseInfo)
                == .open(.journal, .medications))
        let timerInfo: [AnyHashable: Any] = [NotificationIds.Info.kind: "timer", NotificationIds.Info.recordId: "tea"]
        #expect(NotificationResponseAction.decode(actionId: NotificationIds.Action.done,
                                                  categoryId: NotificationIds.Category.timer, userInfo: timerInfo)
                == .timerDone(reminderId: "tea"))
        let reminderInfo: [AnyHashable: Any] = [NotificationIds.Info.kind: "reminder", NotificationIds.Info.recordId: "water"]
        #expect(NotificationResponseAction.decode(actionId: NotificationIds.Action.done,
                                                  categoryId: NotificationIds.Category.reminder, userInfo: reminderInfo)
                == .reminderDone(reminderId: "water"))
        #expect(NotificationResponseAction.decode(actionId: UNNotificationDefaultActionIdentifier,
                                                  categoryId: NotificationIds.Category.reminder, userInfo: reminderInfo)
                == .open(.notes, nil))
        #expect(NotificationResponseAction.decode(actionId: NotificationIds.Action.snooze,
                                                  categoryId: NotificationIds.Category.dose, userInfo: doseInfo) == .snooze)
    }
}

@Suite("System surfaces — widget snapshot")
@MainActor
struct SystemSurfacesSnapshotTests {
    private func sampleSnapshot() -> WidgetSnapshot {
        let store = LeafyStore(inMemory: true)
        SampleData.seed(store, now: now, calendar: calendar)
        return WidgetBridge.snapshot(from: store, sleepAtNight: false, now: now, calendar: calendar)
    }

    @Test func buildsFromSampleData() throws {
        let snapshot = sampleSnapshot()
        #expect(snapshot.name == "Sam")
        #expect(snapshot.greeting == "Good afternoon, Sam")
        let next = try #require(snapshot.nextDose)
        #expect(next.name == "Vitamin D")
        #expect(next.state == .due)
        #expect(snapshot.cue.mood == .notify)
        #expect(snapshot.upcomingDoses.count <= WidgetSnapshot.upcomingLimit)
        #expect(snapshot.upcomingDoses.first == next)
        #expect(snapshot.nextReminder?.text == "Drink a glass of water")
        #expect(snapshot.nextAppointment?.title == "Oncology follow-up")
        #expect(snapshot.nextAppointment?.firstQuestion == "Is the tingling in my fingers expected?")
        #expect(snapshot.symptomCountToday == 1)
        // Morning doses were logged in the sample week.
        #expect(snapshot.doses.contains { $0.name == "Ondansetron" && $0.scheduledFor == at(10, 8) && $0.logStatus == .taken })
    }

    @Test func reEvaluatesAtLaterTimes() throws {
        let snapshot = sampleSnapshot()
        let afternoon = snapshot.resolved(at: at(10, 15), calendar: calendar)
        #expect(afternoon.doses.first { $0.name == "Vitamin D" && calendar.isDate($0.scheduledFor, inSameDayAs: now) }?.state == .notLogged)
        #expect(afternoon.nextDose?.name == "Ondansetron")
        #expect(afternoon.nextDose?.state == .upcoming)
        #expect(afternoon.nextReminder?.text == "Drink a glass of water")
        #expect(snapshot.resolved(at: at(10, 15, 1), calendar: calendar).nextReminder?.text == "Call the pharmacy about the refill")

        let evening = snapshot.resolved(at: at(10, 19, 30), calendar: calendar)
        #expect(evening.nextDose?.state == .due)
        #expect(evening.greeting == "Good evening, Sam")

        let tomorrow = snapshot.resolved(at: at(11, 7), calendar: calendar)
        #expect(tomorrow.symptomCountToday == 0)
    }

    @Test func markingTakenUpdatesStateAndNextDose() {
        let snapshot = sampleSnapshot()
        let marked = snapshot.markingTaken(medicationId: snapshot.nextDose!.medicationId,
                                           scheduledFor: snapshot.nextDose!.scheduledFor, now: now, calendar: calendar)
        #expect(marked.nextDose?.name == "Ondansetron")
        #expect(marked.doses.first { $0.name == "Vitamin D" && $0.scheduledFor == at(10, 12, 30) }?.state == .taken)
        #expect(!marked.hasSameContent(as: snapshot))
    }

    @Test func timelineDatesAreFutureSortedAndBounded() {
        let snapshot = sampleSnapshot()
        let dates = snapshot.timelineDates(after: now, calendar: calendar)
        #expect(!dates.isEmpty)
        #expect(dates.count <= 48)
        #expect(dates == dates.sorted())
        #expect(dates.allSatisfy { $0 > now && $0 <= now.addingTimeInterval(24 * 60 * 60) })
        #expect(dates.contains(at(10, 19)))
        #expect(dates.contains(at(10, 20)))
    }

    @Test func snapshotFileRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = sampleSnapshot()
        #expect(WidgetSnapshotStore.write(snapshot, to: url))
        let read = try #require(WidgetSnapshotStore.read(from: url))
        #expect(read.hasSameContent(as: snapshot))
        let marked = try #require(WidgetSnapshotStore.markDoseTaken(medicationId: snapshot.nextDose!.medicationId,
                                                                    scheduledFor: snapshot.nextDose!.scheduledFor,
                                                                    now: now, url: url))
        #expect(WidgetSnapshotStore.read(from: url)?.nextDose == marked.nextDose)
        #expect(WidgetSnapshot.placeholder(now: now, calendar: calendar).isEmpty)
        #expect(WidgetSnapshot.sample(now: now, calendar: calendar).nextDose != nil)
    }

    @Test func activityStateStaysSmall() throws {
        let long = String(repeating: "Leafy heard a very long sentence. ", count: 40)
        let state = LeafyActivityAttributes.ContentState(kind: .assistant, phase: .listening, headline: "Listening",
                                                         detail: long, pose: "smile")
        #expect(state.detail.count == LeafyActivityAttributes.ContentState.detailLimit)
        #expect(state.detail.hasPrefix("…"))
        #expect(try JSONEncoder().encode(state).count < 4096)
    }

    @Test func nextDoseActivityOnlyWithinTheHour() {
        let medication = ondansetron()
        #expect(LiveActivityController.doseToShow(medications: [medication], logs: [], now: at(10, 19, 15),
                                                  calendar: calendar)?.scheduledFor == at(10, 20))
        #expect(LiveActivityController.doseToShow(medications: [medication], logs: [], now: at(10, 17),
                                                  calendar: calendar) == nil)
        let taken = DoseLog(medicationId: medication.id, scheduledFor: at(10, 20), takenAt: at(10, 19, 20))
        #expect(LiveActivityController.doseToShow(medications: [medication], logs: [taken], now: at(10, 19, 30),
                                                  calendar: calendar) == nil)
    }
}

@Suite("System surfaces — widget inbox and intents")
@MainActor
struct SystemSurfacesInboxTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString).json")
    }

    private func tempDefaults() -> UserDefaults {
        UserDefaults(suiteName: "leafy.tests.\(UUID().uuidString)")!
    }

    @Test func inboxRoundTripIsIdempotent() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let first = WidgetInboxAction.markDoseTaken(medicationId: "med-ond", scheduledFor: at(10, 20), at: at(10, 19, 55))
        let duplicate = WidgetInboxAction.markDoseTaken(medicationId: "med-ond", scheduledFor: at(10, 20), at: at(10, 19, 58))
        let second = WidgetInboxAction.markDoseTaken(medicationId: "med-ond", scheduledFor: at(11, 8))
        #expect(first.id == duplicate.id)
        #expect(WidgetInbox.append(first, to: url))
        #expect(!WidgetInbox.append(duplicate, to: url))
        #expect(WidgetInbox.append(second, to: url))
        #expect(WidgetInbox.pending(at: url).map(\.id) == [first.id, second.id])
        #expect(WidgetInbox.drain(at: url).count == 2)
        #expect(WidgetInbox.pending(at: url).isEmpty)
        #expect(WidgetInbox.drain(at: url).isEmpty)
    }

    @Test func applyingTheInboxLogsEachDoseOnce() {
        let store = LeafyStore(inMemory: true)
        store.save(ondansetron())
        let action = WidgetInboxAction.markDoseTaken(medicationId: "med-ond", scheduledFor: at(10, 20), at: at(10, 19, 55))
        let unknownFresh = WidgetInboxAction.markDoseTaken(medicationId: "not-synced-yet", scheduledFor: at(10, 20),
                                                           at: at(10, 19))
        let unknownOld = WidgetInboxAction.markDoseTaken(medicationId: "gone", scheduledFor: at(1, 20), at: at(1, 20))
        let result = WidgetBridge.shared.applyInbox([action, action, unknownFresh, unknownOld], into: store, now: now)
        #expect(result.created == 1)
        #expect(result.handledIds == [action.id, unknownOld.id])
        #expect(store.doseLogs.count == 1)
        #expect(store.doseLogs.first?.scheduledFor == at(10, 20))
        #expect(store.doseLogs.first?.takenAt == at(10, 19, 55))
        // Re-delivered (e.g. a crash before the inbox was cleared): already logged, nothing new.
        #expect(WidgetBridge.shared.applyInbox([action], into: store, now: now).created == 0)
        #expect(!WidgetBridge.shared.logDoseOnce(into: store, medicationId: "med-ond", scheduledFor: at(10, 20, 0)))
        #expect(store.doseLogs.count == 1)
        // Un-logged since, then marked again on the widget: logged again.
        store.delete(store.doseLogs[0])
        #expect(WidgetBridge.shared.applyInbox([action], into: store, now: now).created == 1)
        #expect(store.doseLogs.count == 1)
    }

    @Test func aTapThatCouldNotBeSavedIsKeptForLater() {
        let store = LeafyStore(inMemory: true)
        store.save(ondansetron())
        let action = WidgetInboxAction.markDoseTaken(medicationId: "med-ond", scheduledFor: at(10, 20), at: at(10, 19, 55))
        store.willSave = { throw CocoaError(.fileWriteOutOfSpace) }
        store.onFailure = { _ in }
        #expect(WidgetBridge.shared.applyInbox([action], into: store, now: now) == WidgetBridge.InboxResult())
        store.willSave = {}
        #expect(WidgetBridge.shared.applyInbox([action], into: store, now: now).handledIds == [action.id])
    }

    @Test func takenOnAReminderIsKeptWhenItCannotBeSaved() async {
        let store = LeafyStore(inMemory: true)
        store.save(ondansetron())
        store.willSave = { throw CocoaError(.fileWriteOutOfSpace) }
        store.onFailure = { _ in }
        let action = WidgetInboxAction.markDoseTaken(medicationId: "med-ond", scheduledFor: at(10, 20))
        defer { WidgetInbox.remove(ids: [action.id]) }

        #expect(await WidgetBridge.shared.markDoseTaken(in: store, medicationId: "med-ond", scheduledFor: at(10, 20)))

        #expect(store.doseLogs.isEmpty)
        #expect(WidgetInbox.pending().contains { $0.id == action.id })
    }

    @Test func aDoseLoggedWithoutATimeCountsForItsReminderToo() {
        // "Log a dose now" saves no scheduled time. A snoozed 8 o'clock reminder must not log it again.
        let store = LeafyStore(inMemory: true)
        store.save(ondansetron())
        store.logDose(medicationId: "med-ond", scheduledFor: nil, at: at(10, 8, 20))
        #expect(WidgetBridge.hasLog(in: store, medicationId: "med-ond", scheduledFor: at(10, 8), calendar: calendar))
        #expect(!WidgetBridge.hasLog(in: store, medicationId: "med-ond", scheduledFor: at(10, 20), calendar: calendar))
        #expect(!WidgetBridge.shared.logDoseOnce(into: store, medicationId: "med-ond", scheduledFor: at(10, 8)))
        #expect(store.doseLogs.count == 1)
    }

    @Test func theWidgetOnlyMarksADoseThatIsDue() throws {
        let snapshot = WidgetSnapshot.make(name: "", medications: [ondansetron()], doseLogs: [], reminders: [],
                                           appointments: [], symptomLogs: [], sleepAtNight: false,
                                           now: at(10, 8, 5), calendar: calendar)
        let due = try #require(snapshot.doseToMark)
        #expect(due.scheduledFor == at(10, 8))
        let after = snapshot.markingTaken(medicationId: due.medicationId, scheduledFor: due.scheduledFor,
                                          now: at(10, 8, 6), calendar: calendar)
        #expect(after.nextDose?.scheduledFor == at(10, 20))
        #expect(after.doseToMark == nil)
    }

    @Test func handledActionsLeaveTheInbox() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let first = WidgetInboxAction.markDoseTaken(medicationId: "a", scheduledFor: at(10, 8))
        let second = WidgetInboxAction.markDoseTaken(medicationId: "b", scheduledFor: at(10, 8))
        WidgetInbox.append(first, to: url)
        WidgetInbox.append(second, to: url)
        WidgetInbox.remove(ids: [first.id], at: url)
        #expect(WidgetInbox.pending(at: url).map(\.id) == [second.id])
    }

    @Test func openAssistantRequestIsConsumedOnceAndExpires() {
        let defaults = tempDefaults()
        WidgetInbox.requestOpenAssistant(at: now, defaults: defaults)
        #expect(WidgetInbox.consumeOpenAssistantRequest(now: now.addingTimeInterval(5), defaults: defaults))
        #expect(!WidgetInbox.consumeOpenAssistantRequest(now: now.addingTimeInterval(6), defaults: defaults))
        WidgetInbox.requestOpenAssistant(at: now, defaults: defaults)
        #expect(!WidgetInbox.consumeOpenAssistantRequest(now: now.addingTimeInterval(2 * 60), defaults: defaults))
    }

    @Test func urgentSymptomsLeadWithCareTeamAdvice() {
        #expect(IntentUrgency.warning(for: "Chest pain") != nil)
        #expect(IntentUrgency.warning(for: "I have a fever after chemo") != nil)
        #expect(IntentUrgency.warning(for: "trouble breathing") != nil)
        #expect(IntentUrgency.warning(for: "headache") == nil)
        #expect(IntentUrgency.logDialog(symptom: "Headache", severity: 6, warning: nil) == "Logged headache, 6 out of 10.")
        #expect(IntentUrgency.logDialog(symptom: "Chest pain", severity: nil, warning: "Call your care team.")
                == "Call your care team. Logged chest pain. You can set how strong it is in your journal.")
        let parsed = IntentUrgency.severity(fromSymptom: "bad headache")
        #expect(parsed.symptom == "headache")
        #expect(parsed.severity == 7)
        #expect(IntentUrgency.severity(fromSymptom: "nausea").severity == nil)
    }

    @Test func whatsNextSummarisesDoseReminderAndAppointment() {
        let text = IntentSummary.whatsNext(
            medications: [ondansetron()], logs: [],
            reminders: [Reminder(id: "water", text: "Drink a glass of water", dueAt: at(10, 15))],
            appointments: [Appointment(title: "Oncology follow-up", startsAt: at(12, 10, 30))],
            now: now, calendar: calendar)
        #expect(text.hasPrefix("Next dose: Ondansetron 8 mg at "))
        #expect(text.contains("Reminder: Drink a glass of water at "))
        #expect(text.contains("Appointment: Oncology follow-up on "))
        #expect(IntentSummary.whatsNext(medications: [], logs: [], reminders: [], appointments: [], now: now)
                == "Nothing is scheduled right now.")
    }
}

@Suite("System surfaces — widget gallery")
@MainActor
struct SystemSurfacesGalleryTests {
    /// Draws every widget and Live Activity preview from sample data (the same views the widget
    /// extension uses) and saves a PNG next to the test host's temporary files.
    @Test func galleryRendersEveryPreview() throws {
        let snapshot = WidgetSnapshot.sample(now: now, calendar: calendar)
        let board = WidgetGalleryBoard(snapshot: snapshot, now: now)
            .padding(16)
            .frame(width: 402)
            .background(WidgetGalleryWallpaper())
        let renderer = ImageRenderer(content: board)
        renderer.scale = 2
        let image = try #require(renderer.uiImage)
        #expect(image.size.width == 402)
        #expect(image.size.height > 900)
        let data = try #require(image.pngData())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("leafy-widget-gallery.png")
        try data.write(to: url)
        print("Widget gallery rendered to \(url.path)")
    }
}
