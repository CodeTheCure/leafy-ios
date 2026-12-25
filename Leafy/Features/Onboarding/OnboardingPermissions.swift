import AVFoundation
import Speech
import UIKit
import UserNotifications

/// Microphone, speech and notification permissions for onboarding, in plain states.
enum OnboardingPermissions {
    enum State: Equatable {
        case notAsked, granted, denied
    }

    static func microphone() -> State {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .notAsked
        }
    }

    static func speech() -> State {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        default: return .notAsked
        }
    }

    /// Both are needed to hear you; the combined state is the weaker one.
    static func listening() -> State {
        combine(microphone(), speech())
    }

    static func combine(_ first: State, _ second: State) -> State {
        if first == .denied || second == .denied { return .denied }
        if first == .granted && second == .granted { return .granted }
        return .notAsked
    }

    /// Asks for the microphone, then speech recognition. Returns the combined result.
    static func requestListening() async -> State {
        let microphone = await AVAudioApplication.requestRecordPermission()
        let speech = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        return combine(microphone ? .granted : .denied, speech ? .granted : .denied)
    }

    @MainActor
    static func notifications() async -> State {
        switch await NotificationScheduler.shared.authorizationStatus() {
        case .authorized, .provisional, .ephemeral: return .granted
        case .denied: return .denied
        default: return .notAsked
        }
    }

    @MainActor
    static func requestNotifications() async -> State {
        await NotificationScheduler.shared.requestAuthorization() ? .granted : .denied
    }

    /// Leafy's page in the Settings app, for permissions turned off earlier.
    static var settingsURL: URL? { URL(string: UIApplication.openSettingsURLString) }
}
