import CryptoKit
import Foundation
import LeafyCore
import LeafySync
import OSLog

/// The `secrets` collection: AI provider keys travel end-to-end encrypted only while "Use my AI keys
/// on my other devices" is on. Values live in the Keychain on each device, never in the record store.
///
/// - On: a key that changed here is pushed; a key the person removed here is tombstoned; pulled keys
///   are written to the Keychain.
/// - Off: nothing is sent and pulled keys are ignored. Turning sharing off never deletes a key
///   anywhere (the Mac removes its copy when it sees a tombstone).
/// Only an explicit removal sends a tombstone: a key that merely can't be read (a restored backup, a
/// locked Keychain) sends nothing. A remote tombstone never deletes a key from this iPhone.
@MainActor
final class SyncSecretsBridge {
    static let providerIds = ["anthropic", "groq"]

    private let vault: SyncSecretVault
    private let defaults: SyncDefaults
    private let isEnabled: @MainActor () -> Bool
    private let log = Logger(subsystem: "org.codethecure.leafy", category: "sync")

    init(vault: SyncSecretVault, defaults: SyncDefaults, isEnabled: @escaping @MainActor () -> Bool) {
        self.vault = vault
        self.defaults = defaults
        self.isEnabled = isEnabled
    }

    var isSharing: Bool { isEnabled() }

    /// The person saved or removed a key in Settings.
    func noteEdit(providerId: String, removed: Bool, now: Date = Date()) {
        var edits = defaults.secretEdits
        // A removal made while sharing is off stays on this iPhone.
        edits[providerId] = removed && !isEnabled() ? nil : SyncSecretEdit(at: LeafyDates.epochMillis(now), removed: removed)
        defaults.secretEdits = edits
    }

    /// Another person starts fresh on this iPhone: the last one's keys leave it, and nothing is sent.
    func removeFromThisDevice() {
        Self.providerIds.forEach(vault.removeSecret)
        defaults.secretEdits = [:]
    }

    /// Secret records this device should push now. Call after pulling.
    func pendingRecords(userId: String, deviceId: String) -> [SyncPlainRecord] {
        guard isEnabled() else { return [] }
        let states = defaults.secretStates(for: userId)
        let edits = defaults.secretEdits
        return Self.providerIds.compactMap { providerId in
            let state = states[providerId]
            let edit = edits[providerId]
            // A key with no known edit time loses to any dated copy (the Mac does the same).
            let millis = max(edit?.at ?? 1, (state?.modifiedAt ?? 0) + 1)
            if let value = currentValue(providerId) {
                guard state?.fingerprint != Self.fingerprint(value) || state?.deleted == true && edit != nil else { return nil }
                return record(providerId: providerId, value: value, millis: millis, deviceId: deviceId)
            }
            guard edit?.removed == true else { return nil }
            return SyncPlainRecord(id: "secret:\(providerId)", collection: .secrets, json: RecordCodec.emptyObject,
                                   modifiedAt: millis, deviceId: deviceId, deleted: true)
        }
    }

    /// Records the outcome of pushing `records`.
    func didPush(_ records: [SyncPlainRecord], outcome: SyncPushOutcome, userId: String) {
        var states = defaults.secretStates(for: userId)
        var edits = defaults.secretEdits
        for record in records where outcome.accepted[record.id] != nil {
            guard let providerId = Self.providerId(fromRecordId: record.id) else { continue }
            let fingerprint = record.deleted ? nil : currentValue(providerId).map(Self.fingerprint)
            states[providerId] = SyncSecretState(modifiedAt: record.modifiedAt, deviceId: record.deviceId,
                                                 fingerprint: fingerprint, deleted: record.deleted)
            edits[providerId] = nil
        }
        defaults.setSecretStates(states, for: userId)
        defaults.secretEdits = edits
    }

    /// Applies pulled secret rows (last-writer-wins). Returns how many changed something and the ids
    /// this build couldn't read.
    @discardableResult
    func applyRemote(_ records: [SyncPlainRecord], userId: String) -> (applied: Int, unreadable: [String]) {
        guard isEnabled(), !records.isEmpty else { return (0, []) }
        var states = defaults.secretStates(for: userId)
        var edits = defaults.secretEdits
        var applied = 0
        var unreadable: [String] = []
        for record in records {
            guard let providerId = Self.providerId(fromRecordId: record.id) else {
                log.info("Ignored a synced secret with an unknown id")
                unreadable.append(record.id)
                continue
            }
            let synced = states[providerId].map { RecordVersion(modifiedAt: $0.modifiedAt, deviceId: $0.deviceId) }
            let edited = edits[providerId].map { RecordVersion(modifiedAt: $0.at, deviceId: "") }
            guard SyncOrder.remoteWins(record.version, over: [synced, edited].compactMap { $0 }.max()) else { continue }
            if record.deleted {
                // Keep this iPhone's key; remember the current value so it isn't pushed straight back.
                states[providerId] = SyncSecretState(modifiedAt: record.modifiedAt, deviceId: record.deviceId,
                                                     fingerprint: currentValue(providerId).map(Self.fingerprint), deleted: true)
            } else {
                guard let secret = try? RecordCodec.decode(SecretRecord.self, from: record.json),
                      secret.providerId == providerId,
                      !secret.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    log.error("Skipped a synced secret that didn't decode")
                    unreadable.append(record.id)
                    continue
                }
                do {
                    try vault.setSecret(secret.value, for: providerId)
                } catch {
                    log.error("Couldn't save a synced key to the Keychain: \(error.localizedDescription, privacy: .public)")
                    unreadable.append(record.id)
                    continue
                }
                states[providerId] = SyncSecretState(modifiedAt: record.modifiedAt, deviceId: record.deviceId,
                                                     fingerprint: Self.fingerprint(secret.value), deleted: false)
            }
            edits[providerId] = nil
            applied += 1
        }
        defaults.setSecretStates(states, for: userId)
        defaults.secretEdits = edits
        return (applied, unreadable)
    }

    // MARK: - Helpers

    static func providerId(fromRecordId id: String) -> String? {
        let prefix = "secret:"
        guard id.hasPrefix(prefix) else { return nil }
        let providerId = String(id.dropFirst(prefix.count))
        return providerIds.contains(providerId) ? providerId : nil
    }

    static func fingerprint(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func currentValue(_ providerId: String) -> String? {
        guard let value = vault.secret(for: providerId)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private func record(providerId: String, value: String, millis: Int64, deviceId: String) -> SyncPlainRecord? {
        guard let json = try? RecordCodec.encode(SecretRecord(providerId: providerId, value: value), preserving: nil) else {
            return nil
        }
        return SyncPlainRecord(id: "secret:\(providerId)", collection: .secrets, json: json, modifiedAt: millis,
                               deviceId: deviceId, deleted: false)
    }
}
