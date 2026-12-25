import Contacts
import Foundation

/// Finds a phone number for a spoken name in the person's contacts (or takes a spoken number as is).
/// Calls and texts always show the exact name and number for confirmation before anything happens.
enum AssistantContactLookup {
    struct Match: Equatable, Sendable {
        var name: String
        var number: String
        var label: String?
    }

    enum Failure: Error, Equatable {
        case denied
        case notFound(String)
        case noNumber(String)

        var message: String {
            switch self {
            case .denied:
                return "I can't see your contacts. You can allow it in the Settings app under Leafy → Contacts."
            case .notFound(let name):
                return "I couldn't find \(name) in your contacts."
            case .noNumber(let name):
                return "\(name) doesn't have a phone number in your contacts."
            }
        }
    }

    /// Lower-cased names, loaded once contacts access is allowed (for "text Maya Smith I'm late").
    @MainActor private static var knownNames: Set<String> = []
    @MainActor private static var loadedNames = false

    @MainActor
    static func isKnownName(_ name: String) -> Bool {
        knownNames.contains(name.lowercased())
    }

    /// Loads names in the background if access was already granted (never prompts).
    @MainActor
    static func preloadNames() {
        guard !loadedNames, isAuthorized(CNContactStore.authorizationStatus(for: .contacts)) else { return }
        loadedNames = true
        Task.detached(priority: .utility) {
            let names = allNames()
            await MainActor.run { knownNames = names }
        }
    }

    static func isAuthorized(_ status: CNAuthorizationStatus) -> Bool {
        if status == .authorized { return true }
        if #available(iOS 18.0, *), status == .limited { return true }
        return false
    }

    /// A number said out loud ("911", "+1 555 123 4567"), or nil.
    static func spokenNumber(_ text: String) -> String? {
        let allowed = CharacterSet(charactersIn: "+0123456789 -().")
        guard text.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        let digits = text.filter(\.isNumber)
        return digits.count >= 3 ? text.trimmingCharacters(in: .whitespaces) : nil
    }

    static func find(_ spoken: String) async -> Result<Match, Failure> {
        let name = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = spokenNumber(name) { return .success(Match(name: number, number: number, label: nil)) }
        let store = CNContactStore()
        var status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            status = granted ? .authorized : .denied
        }
        guard isAuthorized(status) else { return .failure(.denied) }
        return await Task.detached(priority: .userInitiated) { search(name, store: store) }.value
    }

    private static let keys: [CNKeyDescriptor] = [
        CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor,
        CNContactNicknameKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor,
        CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
    ]

    private static func search(_ name: String, store: CNContactStore) -> Result<Match, Failure> {
        var contacts = (try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)) ?? []
        if contacts.isEmpty, let first = name.split(separator: " ").first, first.count < name.count {
            contacts = (try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: String(first)), keysToFetch: keys)) ?? []
        }
        guard !contacts.isEmpty else { return .failure(.notFound(name)) }
        let lower = name.lowercased()
        let ranked = contacts.sorted { score($0, lower) > score($1, lower) }
        guard let best = ranked.first(where: { !$0.phoneNumbers.isEmpty }) else {
            return .failure(.noNumber(displayName(ranked[0]) ?? name))
        }
        let preferred = best.phoneNumbers.first { [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone].contains($0.label ?? "") }
            ?? best.phoneNumbers[0]
        let label = preferred.label.map { CNLabeledValue<CNPhoneNumber>.localizedString(forLabel: $0) }
        return .success(Match(name: displayName(best) ?? name, number: preferred.value.stringValue, label: label))
    }

    private static func score(_ contact: CNContact, _ lower: String) -> Int {
        let full = (displayName(contact) ?? "").lowercased()
        if full == lower { return 4 }
        if contact.nickname.lowercased() == lower { return 3 }
        if contact.givenName.lowercased() == lower { return 2 }
        return contact.phoneNumbers.isEmpty ? 0 : 1
    }

    private static func displayName(_ contact: CNContact) -> String? {
        let formatted = CNContactFormatter.string(from: contact, style: .fullName)
        if let formatted, !formatted.isEmpty { return formatted }
        return contact.nickname.isEmpty ? nil : contact.nickname
    }

    private static func allNames() -> Set<String> {
        let store = CNContactStore()
        let request = CNContactFetchRequest(keysToFetch: keys)
        var names = Set<String>()
        try? store.enumerateContacts(with: request) { contact, _ in names.formUnion(spokenNames(for: contact)) }
        return names
    }

    /// What people call this person: full name, first name and nickname.
    static func spokenNames(for contact: CNContact) -> Set<String> {
        let names = [CNContactFormatter.string(from: contact, style: .fullName) ?? "", contact.givenName, contact.nickname]
        return Set(names.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
    }

    /// `tel:` digits (keeps a leading +).
    static func dialable(_ number: String) -> String {
        let trimmed = number.trimmingCharacters(in: .whitespaces)
        let digits = trimmed.filter(\.isNumber)
        return trimmed.hasPrefix("+") ? "+" + digits : digits
    }
}
