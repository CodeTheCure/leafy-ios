import Foundation
@testable import Leafy
import LeafyCore
import SwiftUI
import Testing

@Suite("Screens: deep links, the assistant sheet and the Lock Screen")
@MainActor
struct ScreensNavigationTests {
    private func open(_ link: String, in model: AppModel) {
        model.handle(url: URL(string: link)!)
    }

    @Test func notesLinksPickTheSegment() {
        let model = AppModel()
        open("leafy://notes/reminders", in: model)
        #expect(model.selectedTab == .notes && model.notesSegment == .reminders)
        open("leafy://memory", in: model)
        #expect(model.notesSegment == .memory)
        open("leafy://notes", in: model)
        #expect(model.notesSegment == .notes)
    }

    @Test func linksLeaveThePushedScreen() {
        let model = AppModel()
        model.journalPath.append(JournalRoute.medication("m1"))
        model.todayPath.append(JournalRoute.appointment("a1"))
        model.notesPath = [.facts]
        model.chatPath = [ChatRoute(id: "c1")]

        open("leafy://journal/appointments", in: model)
        open("leafy://today", in: model)
        open("leafy://notes/reminders", in: model)
        open("leafy://chat", in: model)

        #expect(model.journalPath.isEmpty && model.todayPath.isEmpty)
        #expect(model.notesPath.isEmpty && model.chatPath.isEmpty)
        #expect(model.journalSection == .appointments)
        open("leafy://settings", in: model)
        #expect(model.settingsResetCount == 1)
    }

    @Test func everyRequestToListenIsNewEvenWhileTheSheetIsOpen() {
        let model = AppModel()
        model.presentAssistant(listen: true)
        model.presentAssistant(listen: true)
        #expect(model.listenRequest == 2)
        model.presentAssistant(listen: false)
        #expect(model.listenRequest == 2)
    }

    @Test func theScreenOnTopPresentsTheAssistant() {
        let model = AppModel()
        let editor = UUID()
        model.addSheetHost(editor)
        model.presentAssistant()
        #expect(model.assistantBinding(for: editor).wrappedValue)
        #expect(!model.assistantBinding(for: nil).wrappedValue)

        model.assistantDidAppear()
        model.removeSheetHost(editor)
        #expect(!model.isAssistantPresented)
    }

    /// "Say it instead": iOS reports the form dismissed before it reports it gone.
    @Test func leafyAskedForWhileAFormClosesOpensFromTheScreenBelow() {
        let model = AppModel()
        let form = UUID()
        model.presentAssistant()
        model.assistantDidAppear()
        model.isAssistantPresented = false
        model.addSheetHost(form)

        model.presentAssistant()
        model.removeSheetHost(form)

        #expect(model.assistantBinding(for: nil).wrappedValue)
    }

    @Test func setupLeavesOutSyncUntilItCanBeUsed() {
        let without = OnboardingStep.shown(syncIsSetUp: false)
        #expect(!without.contains(.sync))
        #expect(OnboardingStep.ai.next(in: without) == .tryIt)
        #expect(OnboardingStep.tryIt.previous(in: without) == .ai)
        #expect(OnboardingStep.done.next(in: without) == nil)

        let with = OnboardingStep.shown(syncIsSetUp: true)
        #expect(with == OnboardingStep.allCases)
        #expect(OnboardingStep.ai.next(in: with) == .sync)
    }

    @Test func lockScreenHidesNamesUnlessAskedFor() {
        let time = Date()
        let hidden = LockScreenPrivacy.dose("Ondansetron 8 mg", at: time, showsNames: false)
        #expect(!hidden.contains("Ondansetron"))
        #expect(hidden.hasPrefix("Time for your ") && hidden.hasSuffix(" medicine"))
        #expect(LockScreenPrivacy.dose("Ondansetron 8 mg", at: time, showsNames: true) == "Ondansetron 8 mg")

        let state = LeafyActivityAttributes.ContentState(kind: .dose, headline: "Ondansetron", pose: "smile",
                                                         doseName: "Ondansetron", doseTime: time)
        #expect(!state.accessibilitySummary(showsNames: false).contains("Ondansetron"))

        let heard = LeafyActivityAttributes.ContentState(kind: .assistant, phase: .working, headline: "Text Maya?",
                                                         detail: "Log a headache", pose: "smile")
        let timer = LeafyActivityAttributes.ContentState(kind: .timer, headline: "Chemo pump", detail: "Chemo pump",
                                                         pose: "smile", timerEnd: time)
        for state in [heard, timer] {
            let hidden = [state.title(showsNames: false), state.visibleDetail(showsNames: false),
                          state.accessibilitySummary(showsNames: false)].joined(separator: " ")
            #expect(!hidden.contains("Maya") && !hidden.contains("headache") && !hidden.contains("Chemo"))
            #expect(state.title(showsNames: true) == state.headline)
            #expect(state.accessibilitySummary(showsNames: true).contains(state.detail))
        }

        let reminder = WidgetSnapshot.ReminderItem(id: "r", text: "Take Ondansetron", dueAt: time, isTimer: false,
                                                   repeatsDaily: false)
        #expect(WidgetNextThing.reminder(reminder).lockScreenTitle(showsNames: false) == "You have a reminder")
    }
}
