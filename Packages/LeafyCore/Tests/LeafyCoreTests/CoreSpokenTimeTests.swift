import Foundation
import LeafyCore
import Testing

@Suite("Spoken time")
struct CoreSpokenTimeTests {
    @Test func pausesToThinkCountForLittle() {
        var meter = SpokenTimeMeter()
        let start = Date(timeIntervalSince1970: 1_000)
        for offset in [5.0, 5.5, 6.0, 30.0] { meter.heard(at: start.addingTimeInterval(offset)) }
        #expect(meter.milliseconds == 2_100)
        #expect(SpokenTimeMeter().milliseconds == 0)
    }

    @Test func typedRequestsAreLeftOutOfTheSpeechInsight() {
        let now = Date(timeIntervalSince1970: 10_000_000)
        let typed = (0..<12).map { index in
            HistoryItem(createdAt: now.addingTimeInterval(Double(-index) * 86_400 - 60), mode: .ask, source: .phone, status: .ok, raw: "um um what is on my list today",
                        output: "", durationMs: 0)
        }
        #expect(SpeechMetrics.gentleInsight(history: typed, now: now) == nil)
    }
}
