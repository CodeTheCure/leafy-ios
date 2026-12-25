import Foundation

/// Date helpers matching the desktop wire format: ISO-8601 UTC strings with milliseconds
/// (`2026-11-26T15:00:00.000Z`), local calendar days as `YYYY-MM-DD`, clock times as `HH:mm`.
public enum LeafyDates {
    private static let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: TimeZone(identifier: "UTC")!)
    private static let withoutFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: false, timeZone: TimeZone(identifier: "UTC")!)

    /// `2026-11-26T15:00:00.000Z`
    public static func iso(_ date: Date) -> String {
        withFraction.format(date)
    }

    /// Parses ISO-8601 with or without fractional seconds and with `Z` or a numeric offset.
    public static func parse(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let date = try? withFraction.parse(trimmed) { return date }
        if let date = try? withoutFraction.parse(trimmed) { return date }
        // Offsets such as +05:30 are handled by ISO8601DateFormatter.
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: trimmed) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: trimmed)
    }

    /// Local calendar day, `YYYY-MM-DD`.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Start of the local day for `YYYY-MM-DD`, or nil when malformed.
    public static func date(fromDay text: String, calendar: Calendar = .current) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// `HH:mm` (24-hour) → (hour, minute), or nil when malformed.
    public static func clock(_ text: String) -> (hour: Int, minute: Int)? {
        let parts = text.split(separator: ":").map { Int($0) }
        guard parts.count == 2, let hour = parts[0], let minute = parts[1],
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }

    /// `HH:mm` for a date in the given calendar's time zone.
    public static func clockString(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    public static func epochMillis(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    public static func fromEpochMillis(_ millis: Int64) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }
}

/// Shared JSON coders: dates as ISO strings with milliseconds, stable key order.
public enum LeafyJSON {
    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted] : [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(LeafyDates.iso(date))
        }
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                if let date = LeafyDates.parse(text) { return date }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO-8601 date: \(text)")
            }
            // Tolerate epoch milliseconds from older clients.
            let millis = try container.decode(Double.self)
            return Date(timeIntervalSince1970: millis / 1000)
        }
        return decoder
    }
}

/// Fresh record ids. Desktop base36 ids and mobile UUIDs both match `^[A-Za-z0-9:_-]{1,64}$`.
public enum LeafyIds {
    public static func make() -> String {
        UUID().uuidString.lowercased()
    }

    public static func isValid(_ id: String) -> Bool {
        guard (1...64).contains(id.count) else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "a"..."z", "A"..."Z", "0"..."9", ":", "_", "-": return true
            default: return false
            }
        }
    }
}
