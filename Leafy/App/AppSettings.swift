import Foundation
import Observation
import SwiftUI

/// Which brain answers when the local router can't: Apple's on-device model first by default.
enum AIProviderChoice: String, CaseIterable, Codable, Identifiable, Sendable {
    case onDevice
    case claude
    case groq

    var id: String { rawValue }

    var title: String {
        switch self {
        case .onDevice: return "On this iPhone"
        case .claude: return "Claude"
        case .groq: return "Groq"
        }
    }

    var detail: String {
        switch self {
        case .onDevice: return "Apple Intelligence on your iPhone. Nothing leaves your phone."
        case .claude: return "Anthropic's Claude, using your own API key."
        case .groq: return "Groq, using your own API key."
        }
    }

    /// Desktop provider id used for Keychain accounts and the `secrets` collection.
    var providerId: String? {
        switch self {
        case .onDevice: return nil
        case .claude: return "anthropic"
        case .groq: return "groq"
        }
    }
}

enum ClaudeModel: String, CaseIterable, Identifiable, Sendable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .opus: return "Claude Opus (most capable)"
        case .sonnet: return "Claude Sonnet (balanced)"
        case .haiku: return "Claude Haiku (fastest)"
        }
    }
}

enum GroqModel: String, CaseIterable, Identifiable, Sendable {
    case gptOss120 = "openai/gpt-oss-120b"
    case gptOss20 = "openai/gpt-oss-20b"
    case llama70 = "llama-3.3-70b-versatile"

    var id: String { rawValue }
}

enum ThemeChoice: String, CaseIterable, Identifiable, Sendable {
    case dark, light, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        case .system: return "Match iPhone"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

enum LeafySize: String, CaseIterable, Identifiable, Sendable {
    case small, medium, large

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// Points per Leafy pixel on Today.
    var scale: CGFloat {
        switch self {
        case .small: return 3
        case .medium: return 4
        case .large: return 5
        }
    }
}

/// Every preference, persisted in UserDefaults. Read anywhere via `AppSettings.shared`.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    @ObservationIgnored private let defaults: UserDefaults

    // Onboarding
    var onboardingDone: Bool { didSet { defaults.set(onboardingDone, forKey: Keys.onboardingDone) } }

    // AI
    var aiProvider: AIProviderChoice { didSet { defaults.set(aiProvider.rawValue, forKey: Keys.aiProvider) } }
    var claudeModel: ClaudeModel { didSet { defaults.set(claudeModel.rawValue, forKey: Keys.claudeModel) } }
    var groqModel: GroqModel { didSet { defaults.set(groqModel.rawValue, forKey: Keys.groqModel) } }
    /// "Use my AI keys on my other devices" — sync keys through the E2E `secrets` collection.
    var syncAIKeys: Bool { didSet { defaults.set(syncAIKeys, forKey: Keys.syncAIKeys) } }

    // Voice
    /// 0.3…0.6 (`AVSpeechUtterance` rate; 0.5 is the system default).
    var speechRate: Double { didSet { defaults.set(speechRate, forKey: Keys.speechRate) } }
    /// End-of-speech silence, 1–5 s (default 2.2 s — generous for people who pause to find words).
    var endOfSpeechSilence: Double { didSet { defaults.set(endOfSpeechSilence, forKey: Keys.endOfSpeechSilence) } }
    var speakReplies: Bool { didSet { defaults.set(speakReplies, forKey: Keys.speakReplies) } }
    /// Identifier of the chosen `AVSpeechSynthesisVoice`, or empty for the default.
    var voiceIdentifier: String { didSet { defaults.set(voiceIdentifier, forKey: Keys.voiceIdentifier) } }

    // Leafy
    var leafySize: LeafySize { didSet { defaults.set(leafySize.rawValue, forKey: Keys.leafySize) } }
    var leafySleepsAtNight: Bool { didSet { defaults.set(leafySleepsAtNight, forKey: Keys.leafySleepsAtNight) } }

    // Privacy
    var historyEnabled: Bool { didSet { defaults.set(historyEnabled, forKey: Keys.historyEnabled) } }
    /// Days to keep history; 0 = forever.
    var historyRetentionDays: Int { didSet { defaults.set(historyRetentionDays, forKey: Keys.historyRetentionDays) } }

    // Accessibility & look
    var calmMode: Bool { didSet { defaults.set(calmMode, forKey: Keys.calmMode) } }
    /// Leafy holds still even if the system allows motion.
    var reduceMotion: Bool { didSet { defaults.set(reduceMotion, forKey: Keys.reduceMotion) } }
    var theme: ThemeChoice { didSet { defaults.set(theme.rawValue, forKey: Keys.theme) } }
    /// Extra text size on top of the system's Dynamic Type (0 = follow system).
    var textSizeBoost: Int { didSet { defaults.set(textSizeBoost, forKey: Keys.textSizeBoost) } }
    var haptics: Bool { didSet { defaults.set(haptics, forKey: Keys.haptics) } }

    enum Keys {
        static let onboardingDone = "settings.onboardingDone"
        static let aiProvider = "settings.aiProvider"
        static let claudeModel = "settings.claudeModel"
        static let groqModel = "settings.groqModel"
        static let syncAIKeys = "settings.syncAIKeys"
        static let speechRate = "settings.speechRate"
        static let endOfSpeechSilence = "settings.endOfSpeechSilence"
        static let speakReplies = "settings.speakReplies"
        static let voiceIdentifier = "settings.voiceIdentifier"
        static let leafySize = "settings.leafySize"
        static let leafySleepsAtNight = "settings.leafySleepsAtNight"
        static let historyEnabled = "settings.historyEnabled"
        static let historyRetentionDays = "settings.historyRetentionDays"
        static let calmMode = "settings.calmMode"
        static let reduceMotion = "settings.reduceMotion"
        static let theme = "settings.theme"
        static let textSizeBoost = "settings.textSizeBoost"
        static let haptics = "settings.haptics"
    }

    static let silenceRange: ClosedRange<Double> = 1...5
    static let defaultSilence = 2.2

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        onboardingDone = defaults.bool(forKey: Keys.onboardingDone)
        aiProvider = AIProviderChoice(rawValue: defaults.string(forKey: Keys.aiProvider) ?? "") ?? .onDevice
        claudeModel = ClaudeModel(rawValue: defaults.string(forKey: Keys.claudeModel) ?? "") ?? .opus
        groqModel = GroqModel(rawValue: defaults.string(forKey: Keys.groqModel) ?? "") ?? .gptOss120
        syncAIKeys = defaults.bool(forKey: Keys.syncAIKeys)
        speechRate = defaults.object(forKey: Keys.speechRate) as? Double ?? 0.45
        let silence = defaults.object(forKey: Keys.endOfSpeechSilence) as? Double ?? Self.defaultSilence
        endOfSpeechSilence = min(max(silence, Self.silenceRange.lowerBound), Self.silenceRange.upperBound)
        speakReplies = defaults.object(forKey: Keys.speakReplies) as? Bool ?? true
        voiceIdentifier = defaults.string(forKey: Keys.voiceIdentifier) ?? ""
        leafySize = LeafySize(rawValue: defaults.string(forKey: Keys.leafySize) ?? "") ?? .medium
        leafySleepsAtNight = defaults.object(forKey: Keys.leafySleepsAtNight) as? Bool ?? true
        historyEnabled = defaults.object(forKey: Keys.historyEnabled) as? Bool ?? true
        historyRetentionDays = defaults.object(forKey: Keys.historyRetentionDays) as? Int ?? Self.defaultRetentionDays
        calmMode = defaults.bool(forKey: Keys.calmMode)
        reduceMotion = defaults.bool(forKey: Keys.reduceMotion)
        theme = ThemeChoice(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .dark
        textSizeBoost = defaults.integer(forKey: Keys.textSizeBoost)
        haptics = defaults.object(forKey: Keys.haptics) as? Bool ?? true
    }

    /// Dynamic Type size with the optional boost applied on top of the system size.
    func dynamicTypeSize(base: DynamicTypeSize) -> DynamicTypeSize {
        guard textSizeBoost > 0 else { return base }
        let all = DynamicTypeSize.allCases
        guard let index = all.firstIndex(of: base) else { return base }
        return all[min(all.count - 1, index + textSizeBoost)]
    }

    static let defaultRetentionDays = 90

    /// Another person takes over this iPhone: who sees what, and what is kept, is theirs to choose.
    func forgetPersonalChoices() {
        AppGroup.defaults.removeObject(forKey: LockScreenPrivacy.showNamesKey)
        aiProvider = .onDevice
        historyRetentionDays = Self.defaultRetentionDays
    }

    /// Resets everything to defaults (used by "Delete everything").
    func resetAll() {
        AppGroup.defaults.removeObject(forKey: LockScreenPrivacy.showNamesKey)
        let domainKeys = [Keys.onboardingDone, Keys.aiProvider, Keys.claudeModel, Keys.groqModel, Keys.syncAIKeys,
                          Keys.speechRate, Keys.endOfSpeechSilence, Keys.speakReplies, Keys.voiceIdentifier,
                          Keys.leafySize, Keys.leafySleepsAtNight, Keys.historyEnabled,
                          Keys.historyRetentionDays, Keys.calmMode, Keys.reduceMotion, Keys.theme, Keys.textSizeBoost,
                          Keys.haptics, CloudConsent.key]
        domainKeys.forEach(defaults.removeObject(forKey:))
        let fresh = AppSettings(defaults: defaults)
        onboardingDone = fresh.onboardingDone
        aiProvider = fresh.aiProvider
        claudeModel = fresh.claudeModel
        groqModel = fresh.groqModel
        syncAIKeys = fresh.syncAIKeys
        speechRate = fresh.speechRate
        endOfSpeechSilence = fresh.endOfSpeechSilence
        speakReplies = fresh.speakReplies
        voiceIdentifier = fresh.voiceIdentifier
        leafySize = fresh.leafySize
        leafySleepsAtNight = fresh.leafySleepsAtNight
        historyEnabled = fresh.historyEnabled
        historyRetentionDays = fresh.historyRetentionDays
        calmMode = fresh.calmMode
        reduceMotion = fresh.reduceMotion
        theme = fresh.theme
        textSizeBoost = fresh.textSizeBoost
        haptics = fresh.haptics
    }
}
