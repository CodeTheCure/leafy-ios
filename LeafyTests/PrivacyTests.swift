import Foundation
import LeafyCore
import Testing
@testable import Leafy

/// What may outlive the data it came from, and what a reply may do.
@MainActor
@Suite("Privacy")
struct PrivacyTests {
    @Test func aLinkInAReplyIsWrittenOutAndNotTappable() {
        let text = ChatBubbleText.attributed("Please **call** [your clinic](tel:+15551234567) or see https://example.org/a now.")

        #expect(text.runs.allSatisfy { $0.link == nil })
        #expect(String(text.characters) == "Please call your clinic (tel:+15551234567) or see https://example.org/a now.")
        #expect(text.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
    }

    @Test func removingAKeyTakesBackThePermissionToUseIt() throws {
        let defaults = try #require(UserDefaults(suiteName: "leafy.tests.\(UUID().uuidString)"))
        CloudConsent.set(.claude, in: defaults)

        CloudConsent.keyRemoved(providerId: "groq", in: defaults)
        #expect(CloudConsent.provider(in: defaults) == .claude)

        CloudConsent.keyRemoved(providerId: "anthropic", in: defaults)
        #expect(CloudConsent.provider(in: defaults) == nil)
    }

    @Test func aNewInstallDropsKeysLeftByAnEarlierOne() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: file) }
        var removals = 0

        KeychainStore.removeLeftovers(storeURL: file) { removals += 1 }
        #expect(removals == 1)

        try Data().write(to: file)
        KeychainStore.removeLeftovers(storeURL: file) { removals += 1 }
        #expect(removals == 1)
    }

    @Test func sharedSummariesAreRemovedWithTheData() throws {
        let store = LeafyStore(inMemory: true)
        store.save(SymptomLog(symptom: "Headache", severity: 5, source: .manual))
        let url = try VisitSummaryPDF.write(VisitSummaryBuilder.summary(store: store, now: Date()))
        #expect(FileManager.default.fileExists(atPath: url.path))

        VisitSummaryPDF.removeOldSummaries()

        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func readingTheJournalMakesLaterChangesAsk() {
        let store = LeafyStore(inMemory: true)
        let executor = AssistantToolExecutor(store: store, origin: .agent)

        #expect(executor.whatsNext(["about": "all"]).tainted)
        #expect(executor.summarizeWeek(["days": 7]).tainted)
    }

    @Test func theAssistantForgetsWhenTheDataIsRemoved() {
        let session = AssistantSession.shared
        session.conversation = [.user("Log a headache")]
        session.lastExchangeAt = Date()
        session.lastRequest = (text: "Log a headache", spoken: false)

        session.forgetEverything()

        #expect(session.recentConversation().isEmpty)
        #expect(session.lastRequest == nil)
    }

    @Test func removingTheDataLeavesEveryScreenThatShowedIt() {
        let model = AppModel()
        model.chatPath = [ChatRoute(id: "c1")]
        model.openChatId = "c1"
        let generation = model.dataGeneration

        model.closeScreens()

        #expect(model.chatPath.isEmpty)
        #expect(model.notesPath.isEmpty)
        #expect(model.openChatId == nil)
        #expect(model.dataGeneration == generation + 1)
    }

    @Test func theNextPersonStartsWithTheirOwnPrivacyChoices() throws {
        let settings = AppSettings(defaults: try #require(UserDefaults(suiteName: "leafy.tests.\(UUID().uuidString)")))
        settings.aiProvider = .claude
        settings.historyRetentionDays = 7

        settings.forgetPersonalChoices()

        #expect(settings.aiProvider == .onDevice)
        #expect(settings.historyRetentionDays == AppSettings.defaultRetentionDays)
        #expect(!LockScreenPrivacy.showsNames)
    }
}
