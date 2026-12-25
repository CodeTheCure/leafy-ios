import Foundation

/// The person's permission to use their saved cloud key when Apple's on-device model can't answer.
/// Off until they turn it on; nothing goes to a cloud service without it.
enum CloudConsent {
    static let key = "settings.cloudFallback"

    static func provider(in defaults: UserDefaults = .standard) -> AIProviderChoice? {
        let choice = defaults.string(forKey: key).flatMap(AIProviderChoice.init(rawValue:))
        return choice == .onDevice ? nil : choice
    }

    static func set(_ choice: AIProviderChoice?, in defaults: UserDefaults = .standard) {
        if let choice {
            defaults.set(choice.rawValue, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    /// Agreeing to use one key is not agreeing to use the next one saved.
    static func keyRemoved(providerId: String, in defaults: UserDefaults = .standard) {
        if provider(in: defaults)?.providerId == providerId { set(nil, in: defaults) }
    }

    /// Who answers. Picking Claude or Groq is itself consent; the fallback needs its own.
    static func route(chosen: AIProviderChoice, onDeviceReady: Bool, consented: AIProviderChoice?,
                      hasKey: (AIProviderChoice) -> Bool) -> AIProviderChoice {
        guard chosen == .onDevice, !onDeviceReady, let consented, consented != .onDevice, hasKey(consented) else {
            return chosen
        }
        return consented
    }
}
