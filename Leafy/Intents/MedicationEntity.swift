import AppIntents
import Foundation
import LeafyCore

/// A medication Siri and Shortcuts can name ("I took my Ondansetron").
struct MedicationEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Medication"
    static let defaultQuery = MedicationEntityQuery()

    var id: String
    var name: String
    var dose: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: dose.isEmpty ? nil : "\(dose)",
                              image: DisplayRepresentation.Image(systemName: "pills.fill"))
    }

    init(id: String, name: String, dose: String) {
        self.id = id
        self.name = name
        self.dose = dose
    }

    init(_ medication: Medication) {
        self.init(id: medication.id, name: medication.name, dose: medication.dose)
    }
}

/// Looks medications up in the store (active ones only).
struct MedicationEntityQuery: EntityStringQuery {
    init() {}

    @MainActor
    func entities(for identifiers: [String]) async throws -> [MedicationEntity] {
        let wanted = Set(identifiers)
        return LeafyStore.shared.activeMedications.filter { wanted.contains($0.id) }.map(MedicationEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [MedicationEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return try await suggestedEntities() }
        return LeafyStore.shared.activeMedications
            .filter { $0.name.lowercased().contains(query) || query.contains($0.name.lowercased()) }
            .map(MedicationEntity.init)
    }

    /// Doses due now first, then the rest alphabetically.
    @MainActor
    func suggestedEntities() async throws -> [MedicationEntity] {
        let store = LeafyStore.shared
        let due = Set(DoseSchedule.upcoming(from: Date(), medications: store.medications, logs: store.doseLogs)
            .filter { $0.state == .due }
            .map(\.medicationId))
        return store.activeMedications
            .sorted { (due.contains($0.id) ? 0 : 1, $0.name.lowercased()) < (due.contains($1.id) ? 0 : 1, $1.name.lowercased()) }
            .map(MedicationEntity.init)
    }
}
