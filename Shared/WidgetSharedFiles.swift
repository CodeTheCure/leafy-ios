import Foundation
import LeafyCore
import OSLog

/// Coordinated, atomic JSON files in the App Group. The app and the widget extension are separate
/// processes, so every read-modify-write goes through `NSFileCoordinator`.
enum WidgetSharedFile {
    static let log = Logger(subsystem: "org.codethecure.leafy", category: "widget-files")

    static func read(_ url: URL) -> Data? {
        var coordinationError: NSError?
        var result: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = try? Data(contentsOf: readURL)
        }
        if let coordinationError {
            log.error("Read \(url.lastPathComponent, privacy: .public) failed: \(coordinationError.localizedDescription, privacy: .public)")
        }
        return result
    }

    @discardableResult
    static func write(_ data: Data, to url: URL) -> Bool {
        var coordinationError: NSError?
        var ok = false
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { writeURL in
            ok = writeAtomically(data, to: writeURL)
        }
        if let coordinationError {
            log.error("Write \(url.lastPathComponent, privacy: .public) failed: \(coordinationError.localizedDescription, privacy: .public)")
        }
        return ok
    }

    /// Read-modify-write under one coordinated write. `transform` gets the current bytes (nil when
    /// missing) and returns new bytes, or nil to leave the file alone.
    @discardableResult
    static func update(_ url: URL, _ transform: (Data?) -> Data?) -> Bool {
        var coordinationError: NSError?
        var ok = false
        // Plain coordinated write: exclusive against the other process's reads and writes.
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { writeURL in
            let current = try? Data(contentsOf: writeURL)
            guard let next = transform(current) else { return }
            ok = writeAtomically(next, to: writeURL)
        }
        if let coordinationError {
            log.error("Update \(url.lastPathComponent, privacy: .public) failed: \(coordinationError.localizedDescription, privacy: .public)")
        }
        return ok
    }

    private static func writeAtomically(_ data: Data, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            log.error("Could not write \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

// MARK: - Snapshot file

enum WidgetSnapshotStore {
    static let fileName = "widget-snapshot.json"
    static var defaultURL: URL { AppGroup.containerURL.appendingPathComponent(fileName) }

    static func read(from url: URL = defaultURL) -> WidgetSnapshot? {
        guard let data = WidgetSharedFile.read(url) else { return nil }
        return decode(data)
    }

    @discardableResult
    static func write(_ snapshot: WidgetSnapshot, to url: URL = defaultURL) -> Bool {
        guard let data = try? LeafyJSON.encoder().encode(snapshot) else { return false }
        return WidgetSharedFile.write(data, to: url)
    }

    /// Optimistic "Taken" from the widget: updates the stored snapshot so the widget redraws at once.
    @discardableResult
    static func markDoseTaken(medicationId: String, scheduledFor: Date, now: Date = Date(),
                              url: URL = defaultURL) -> WidgetSnapshot? {
        var updated: WidgetSnapshot?
        WidgetSharedFile.update(url) { data in
            guard let data, let snapshot = decode(data) else { return nil }
            let next = snapshot.markingTaken(medicationId: medicationId, scheduledFor: scheduledFor, now: now)
            updated = next
            return try? LeafyJSON.encoder().encode(next)
        }
        return updated
    }

    static func decode(_ data: Data) -> WidgetSnapshot? {
        do {
            let snapshot = try LeafyJSON.decoder().decode(WidgetSnapshot.self, from: data)
            return snapshot.version == WidgetSnapshot.currentVersion ? snapshot : nil
        } catch {
            WidgetSharedFile.log.error("Unreadable widget snapshot: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

// MARK: - Inbox (actions queued by widgets while the app wasn't running)

struct WidgetInboxAction: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Hashable, Sendable {
        case markDoseTaken
    }

    /// Idempotent: the same dose marked twice has the same id.
    var id: String
    var kind: Kind
    var medicationId: String
    var scheduledFor: Date
    var createdAt: Date

    static func markDoseTaken(medicationId: String, scheduledFor: Date, at date: Date = Date()) -> WidgetInboxAction {
        WidgetInboxAction(id: "dose-taken:\(medicationId)@\(LeafyDates.epochMillis(scheduledFor))", kind: .markDoseTaken,
                          medicationId: medicationId, scheduledFor: scheduledFor, createdAt: date)
    }
}

enum WidgetInbox {
    static let fileName = "widget-inbox.json"
    /// Oldest actions are dropped beyond this (a safety net; the app drains on every launch).
    static let capacity = 100
    static var defaultURL: URL { AppGroup.containerURL.appendingPathComponent(fileName) }

    /// Queues an action. Returns false when it was already queued (or couldn't be written).
    @discardableResult
    static func append(_ action: WidgetInboxAction, to url: URL = defaultURL) -> Bool {
        var added = false
        WidgetSharedFile.update(url) { data in
            var actions = decode(data)
            guard !actions.contains(where: { $0.id == action.id }) else { return nil }
            actions.append(action)
            added = true
            return encode(Array(actions.suffix(capacity)))
        }
        return added
    }

    static func pending(at url: URL = defaultURL) -> [WidgetInboxAction] {
        decode(WidgetSharedFile.read(url))
    }

    /// Removes actions the app has handled (by id), leaving anything queued meanwhile.
    static func remove(ids: Set<String>, at url: URL = defaultURL) {
        guard !ids.isEmpty else { return }
        WidgetSharedFile.update(url) { data in
            let actions = decode(data)
            let remaining = actions.filter { !ids.contains($0.id) }
            return remaining.count == actions.count ? nil : encode(remaining)
        }
    }

    /// Returns every queued action and empties the inbox in one coordinated step.
    static func drain(at url: URL = defaultURL) -> [WidgetInboxAction] {
        var drained: [WidgetInboxAction] = []
        WidgetSharedFile.update(url) { data in
            drained = decode(data)
            return drained.isEmpty ? nil : encode([])
        }
        return drained
    }

    private static func decode(_ data: Data?) -> [WidgetInboxAction] {
        guard let data, !data.isEmpty else { return [] }
        return (try? LeafyJSON.decoder().decode([WidgetInboxAction].self, from: data)) ?? []
    }

    private static func encode(_ actions: [WidgetInboxAction]) -> Data? {
        try? LeafyJSON.encoder().encode(actions)
    }

    // MARK: Open-assistant request (cold launch from a widget, control or Siri)

    static let pendingOpenAssistantKey = "leafy.widget.pendingOpenAssistant"
    /// A request older than this is stale (the person has moved on, so opening the assistant
    /// later would surprise them).
    static let openAssistantMaxAge: TimeInterval = 60

    static func requestOpenAssistant(at date: Date = Date(), defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(date.timeIntervalSince1970, forKey: pendingOpenAssistantKey)
    }

    /// True (once) when a fresh request is waiting; always clears it.
    static func consumeOpenAssistantRequest(now: Date = Date(), defaults: UserDefaults = AppGroup.defaults) -> Bool {
        let stamp = defaults.double(forKey: pendingOpenAssistantKey)
        guard stamp > 0 else { return false }
        defaults.removeObject(forKey: pendingOpenAssistantKey)
        let age = now.timeIntervalSince(Date(timeIntervalSince1970: stamp))
        return age >= -60 && age <= openAssistantMaxAge
    }
}
