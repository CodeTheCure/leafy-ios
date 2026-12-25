import Foundation
import LeafyCore

/// One tool call, from the local router or a model. `input` is the JSON arguments object.
public struct AssistantToolCall: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var input: JSONValue

    public init(id: String = "local_" + UUID().uuidString.lowercased(), name: String, input: JSONValue = .object([:])) {
        self.id = id
        self.name = name
        self.input = input
    }
}

/// Things Leafy answers on its own, with no tool and no model.
public enum RouterQuestion: String, Hashable, Sendable {
    case time, date, help, thanks, greeting
}

/// Leafy's own screens ("open my journal", "show my medications").
public enum RouterScreen: String, Hashable, Sendable, CaseIterable {
    case today, journal, symptoms, medications, appointments, chat, notes, memory, settings
}

/// What the local router understood. Anything it is unsure about returns nil and goes to the agent.
public enum RouterIntent: Hashable, Sendable {
    case tool(AssistantToolCall)
    case answer(RouterQuestion)
    case openScreen(RouterScreen)
    /// "Never mind", "cancel", "that's all".
    case dismiss

    /// The tool call, when this intent is one.
    public var toolCall: AssistantToolCall? {
        if case .tool(let call) = self { return call }
        return nil
    }
}

/// A medication the person has, as the router sees it.
public struct RouterMedication: Hashable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// What the router may look up. App names must match a known app and medications must match the
/// person's list, so ordinary sentences ("I took my dog for a walk") never trigger actions.
public struct RouterContext {
    public var now: Date
    public var calendar: Calendar
    /// The person's medication for a spoken name, or nil.
    public var resolveMedication: (String) -> RouterMedication?
    /// A known app key (see `AssistantKnownApps`) for a spoken app name, or nil.
    public var resolveApp: (String) -> String?
    /// Whether a spoken two-word name is a known contact ("text Maya Smith I'm late").
    public var isKnownContact: (String) -> Bool
    /// The symptom logged earlier in this conversation, so "make it a 7" can change it.
    public var recentSymptom: String?

    public init(now: Date = Date(), calendar: Calendar = .current,
                resolveMedication: @escaping (String) -> RouterMedication? = { _ in nil },
                resolveApp: @escaping (String) -> String? = { AssistantKnownApps.resolve($0)?.key },
                isKnownContact: @escaping (String) -> Bool = { _ in false }) {
        self.now = now
        self.calendar = calendar
        self.resolveMedication = resolveMedication
        self.resolveApp = resolveApp
        self.isKnownContact = isKnownContact
    }

    /// A context whose medication lookup uses `RouterMedicationMatcher` over `medications`.
    public static func with(medications: [RouterMedication], now: Date = Date(), calendar: Calendar = .current,
                            isKnownContact: @escaping (String) -> Bool = { _ in false }) -> RouterContext {
        RouterContext(now: now, calendar: calendar,
                      resolveMedication: { RouterMedicationMatcher.match($0, in: medications) },
                      isKnownContact: isKnownContact)
    }
}
