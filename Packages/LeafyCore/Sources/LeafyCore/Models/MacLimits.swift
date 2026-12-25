import Foundation

/// The limits the Mac puts on synced records (Rivertide `main/data/schemas.ts`, `schemas-care.ts`).
/// The Mac skips a whole record that breaks one, so such a record stays on this iPhone instead,
/// with nothing the person typed cut off.
public enum MacLimits {
    /// Whether the Mac can store this record. Lengths are UTF-16 units, as JavaScript counts them.
    public static func accepts(_ json: Data, in collection: SyncCollection) -> Bool {
        guard let record = RecordCodec.object(from: json) else { return false }
        func text(_ key: String, _ range: ClosedRange<Int>) -> Bool { fits(record[key], range) }
        func list(_ key: String, _ count: Int, each: ClosedRange<Int>) -> Bool {
            guard let items = record[key] as? [Any] else { return true }
            return items.count <= count && items.allSatisfy { fits($0, each) }
        }
        switch collection {
        case .notes: return text("title", 0...200) && text("body", 0...100_000)
        case .facts: return text("label", 1...120) && text("value", 0...2000)
        case .dictionary: return text("term", 1...80) && text("note", 0...200) && list("replaces", 20, each: 1...80)
        case .reminders: return text("text", 1...300)
        case .documents: return text("name", 1...200)
        case .chats: return text("title", 0...200)
        case .medications:
            let times = (record["schedule"] as? [String: Any])?["times"] as? [String] ?? []
            return text("name", 1...200) && text("dose", 0...200) && text("form", 0...100)
                && text("instructions", 0...2000) && times.count <= 24
        case .doseLogs: return text("note", 0...2000)
        case .symptomLogs: return text("symptom", 1...200) && text("notes", 0...5000)
        case .appointments:
            return text("title", 1...300) && text("provider", 0...300) && text("location", 0...500)
                && text("notes", 0...50_000) && list("questions", 200, each: 0...1000)
        case .profile: return text("name", 0...80)
        case .history, .secrets: return true
        }
    }

    /// A missing or null value is fine: whether it is required is the decoder's business.
    private static func fits(_ value: Any?, _ range: ClosedRange<Int>) -> Bool {
        guard let string = value as? String else { return true }
        return range.contains(string.utf16.count)
    }
}
