import Foundation
import LeafyAssistantKit
import Testing

@Suite("Time grammar")
struct AssistantTimeGrammarTests {
    @Test(arguments: [
        ("25", 25.0), ("2.5", 2.5), ("twenty five", 25), ("twenty-five", 25), ("a", 1), ("an", 1),
        ("a couple of", 2), ("few", 3), ("seventeen", 17), ("ninety", 90), ("three hundred", 300), ("zero", 0),
    ])
    func numberWords(text: String, expected: Double) {
        #expect(TimeGrammar.parseNumberWords(text) == expected)
    }

    @Test(arguments: ["banana", "twenty ten", "", "one two three"])
    func notNumbers(text: String) {
        #expect(TimeGrammar.parseNumberWords(text) == nil)
    }

    @Test(arguments: [
        ("10 minutes", 10.0), ("an hour and a half", 90), ("1 hour 30 minutes", 90), ("half an hour", 30),
        ("90 seconds", 1.5), ("a quarter of an hour", 15), ("twenty-five minutes", 25), ("5 mins", 5),
        ("for 10 minutes", 10), ("1 hour and 15 minutes", 75), ("a couple of hours", 120), ("2 hrs", 120),
        ("half a minute", 0.5), ("45 secs", 0.75),
    ])
    func durations(text: String, expected: Double) {
        #expect(TimeGrammar.parseDurationMinutes(text) == expected)
    }

    @Test(arguments: ["tomorrow", "10 apples", "an hour of tv", "minutes", ""])
    func notDurations(text: String) {
        #expect(TimeGrammar.parseDurationMinutes(text) == nil)
    }

    @Test(arguments: [
        ("8", 8, 0, ""), ("8:30", 8, 30, ""), ("8 30 pm", 8, 30, "pm"), ("8:30pm", 8, 30, "pm"),
        ("8 o'clock", 8, 0, ""), ("noon", 12, 0, "pm"), ("midnight", 0, 0, "am"), ("half past 8", 8, 30, ""),
        ("20:15", 20, 15, ""), ("8 a.m.", 8, 0, "am"), ("7 p m", 7, 0, "pm"),
    ])
    func clocks(text: String, hour: Int, minute: Int, meridiem: String) {
        let clock = TimeGrammar.parseClock(text)
        #expect(clock?.hour == hour)
        #expect(clock?.minute == minute)
        #expect((clock?.meridiem?.rawValue ?? "") == meridiem)
    }

    @Test(arguments: ["13 pm", "8:75", "25", "half past twenty", "soon"])
    func notClocks(text: String) {
        #expect(TimeGrammar.parseClock(text) == nil)
    }

    // Now is Thursday 2026-11-26 10:00 in New York.
    @Test(arguments: [
        ("in 20 minutes", "2026-11-26 10:20"),
        ("at 8", "2026-11-26 20:00"),
        ("at 11", "2026-11-26 11:00"),
        ("at 8:30 pm", "2026-11-26 20:30"),
        ("tomorrow at 9", "2026-11-27 09:00"),
        ("tomorrow at 3", "2026-11-27 15:00"),
        ("tonight", "2026-11-26 20:00"),
        ("this afternoon", "2026-11-26 15:00"),
        ("on friday at 3", "2026-11-27 15:00"),
        ("on thursday at 9", "2026-12-03 09:00"),
        ("at noon", "2026-11-26 12:00"),
        ("tomorrow morning", "2026-11-27 09:00"),
        ("at 8 tomorrow", "2026-11-27 08:00"),
        ("monday", "2026-11-30 09:00"),
        ("in an hour and a half", "2026-11-26 11:30"),
        ("at midnight", "2026-11-27 00:00"),
        ("tonight at 9", "2026-11-26 21:00"),
        ("at 8:30 pm tonight", "2026-11-26 20:30"),
    ])
    func moments(text: String, expected: String) {
        let date = TimeGrammar.parseMoment(text, now: Fixture.now, calendar: Fixture.calendar)
        #expect(Fixture.local(date) == expected)
    }

    @Test(arguments: ["this morning", "next tuesday", "whenever", "at banana", "today"])
    func notMoments(text: String) {
        // "today" with no time and "this morning" (already past) are not usable moments.
        let date = TimeGrammar.parseMoment(text, now: Fixture.now, calendar: Fixture.calendar)
        if text == "today" {
            #expect(date == nil || Fixture.local(date) == "2026-11-26 09:00")
        } else {
            #expect(date == nil)
        }
    }

    @Test(arguments: [
        ("call the pharmacy at 3", "2026-11-26 15:00", "call the pharmacy"),
        ("in 10 minutes to check the oven", "2026-11-26 10:10", "check the oven"),
        ("take my pills tomorrow at 9", "2026-11-27 09:00", "take my pills"),
        ("tomorrow morning about the bills", "2026-11-27 09:00", "the bills"),
    ])
    func extractWhen(text: String, expected: String, rest: String) {
        let match = TimeGrammar.extractWhen(text, now: Fixture.now, calendar: Fixture.calendar)
        #expect(Fixture.local(match?.at) == expected)
        #expect(match?.rest == rest)
    }

    @Test func extractWhenNeedsATime() {
        #expect(TimeGrammar.extractWhen("water the plants", now: Fixture.now, calendar: Fixture.calendar) == nil)
    }

    @Test func nearestOccurrenceLeansToTheClosestReading() {
        let clock = TimeGrammar.parseClock("8")!
        let morning = TimeGrammar.nearestOccurrence(of: clock, to: Fixture.now, calendar: Fixture.calendar)
        #expect(Fixture.local(morning) == "2026-11-26 08:00")
        let evening = TimeGrammar.nearestOccurrence(of: clock, to: Fixture.date(2026, 11, 26, 19, 50), calendar: Fixture.calendar)
        #expect(Fixture.local(evening) == "2026-11-26 20:00")
    }

    @Test(arguments: [(10.0, "10 minutes"), (90, "1 hour 30 minutes"), (0.75, "45 seconds"), (60, "1 hour")])
    func spokenDurations(minutes: Double, expected: String) {
        #expect(TimeGrammar.spokenDuration(minutes: minutes) == expected)
    }
}
