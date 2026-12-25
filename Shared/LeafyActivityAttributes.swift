import ActivityKit
import Foundation

/// The one Live Activity type Leafy uses (Dynamic Island + Lock Screen). Started and updated by
/// `LiveActivityController` in the app, drawn by `LeafyLiveActivity` in the widget extension.
/// Content stays small: ActivityKit caps the payload at 4 KB, so text is trimmed on the way in.
struct LeafyActivityAttributes: ActivityAttributes {
    enum Kind: String, Codable, Hashable, Sendable {
        case assistant, timer, dose
    }

    enum Phase: String, Codable, Hashable, Sendable, CaseIterable {
        case listening, thinking, working, speaking, done, error
    }

    struct ContentState: Codable, Hashable, Sendable {
        var kind: Kind
        /// Assistant only.
        var phase: Phase?
        /// Short: "Listening", "Tea", "Ondansetron 8 mg".
        var headline: String
        /// What Leafy heard or is doing, the timer label, or the dose instructions.
        var detail: String
        /// Pose from the pose pack for the little Leafy.
        var pose: String
        /// Timer only.
        var timerStart: Date?
        var timerEnd: Date?
        /// Dose only.
        var medicationId: String?
        var doseName: String?
        var doseTime: Date?
        var updatedAt: Date

        init(kind: Kind, phase: Phase? = nil, headline: String, detail: String = "", pose: String,
             timerStart: Date? = nil, timerEnd: Date? = nil, medicationId: String? = nil,
             doseName: String? = nil, doseTime: Date? = nil, updatedAt: Date = Date()) {
            self.kind = kind
            self.phase = phase
            self.headline = Self.trim(headline, to: Self.headlineLimit)
            self.detail = Self.trim(detail, to: Self.detailLimit)
            self.pose = pose
            self.timerStart = timerStart
            self.timerEnd = timerEnd
            self.medicationId = medicationId
            self.doseName = doseName.map { Self.trim($0, to: Self.headlineLimit) }
            self.doseTime = doseTime
            self.updatedAt = updatedAt
        }

        static let headlineLimit = 60
        /// Keeps the encoded state well under ActivityKit's 4 KB limit, even with multi-byte text.
        static let detailLimit = 280

        /// Keeps the end of long transcripts (the newest words matter most while listening).
        static func trim(_ text: String, to limit: Int) -> String {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count > limit else { return clean }
            return "…" + String(clean.suffix(limit - 1))
        }
    }

    /// Stable key per activity: "assistant", "timer:<id>" or "dose".
    var key: String

    static let assistantKey = "assistant"
    static let doseKey = "dose"
    static func timerKey(_ id: String) -> String { "timer:\(id)" }
}

// MARK: - Presentation helpers shared by the app (requests) and the widget (drawing)

extension LeafyActivityAttributes.Phase {
    /// SF Symbol for the phase: distinct shapes so the phase reads at a glance and in monochrome.
    var symbol: String {
        switch self {
        case .listening: return "waveform"
        case .thinking: return "ellipsis.bubble"
        case .working: return "gearshape.2"
        case .speaking: return "speaker.wave.2.fill"
        case .done: return "checkmark.circle.fill"
        case .error: return "exclamationmark.circle"
        }
    }

    /// Default headline when the caller doesn't give one.
    var title: String {
        switch self {
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .working: return "Working on it"
        case .speaking: return "Leafy is answering"
        case .done: return "Done"
        case .error: return "Something went wrong"
        }
    }

    /// Leafy's pose for the phase (static frames from the matching mood).
    var pose: String {
        switch self {
        case .listening: return "smile"
        case .thinking: return "think-dots"
        case .working: return "typing"
        case .speaking: return "happy"
        case .done: return "thumbs-up"
        case .error: return "confused"
        }
    }

    var isActive: Bool { self != .done && self != .error }
}

extension LeafyActivityAttributes.ContentState {
    /// The title line. What was said, a timer's name and the medicine stay hidden unless `showsNames`.
    func title(showsNames: Bool) -> String {
        switch kind {
        case .assistant:
            let phaseTitle = phase?.title ?? "Leafy"
            return showsNames && !headline.isEmpty ? headline : phaseTitle
        case .timer: return showsNames ? headline : LockScreenPrivacy.timer
        case .dose: return LockScreenPrivacy.dose(doseName ?? headline, at: doseTime, showsNames: showsNames)
        }
    }

    /// The smaller line: what Leafy heard, or a medicine's instructions (which can say what it is for).
    func visibleDetail(showsNames: Bool) -> String { showsNames ? detail : "" }

    /// Accessible one-line summary for VoiceOver on the Lock Screen and in the Dynamic Island.
    func accessibilitySummary(showsNames: Bool) -> String {
        switch kind {
        case .assistant:
            let phaseText = phase?.title ?? headline
            let shown = visibleDetail(showsNames: showsNames)
            return shown.isEmpty ? "Leafy: \(phaseText)" : "Leafy: \(phaseText). \(shown)"
        case .timer:
            let name = showsNames ? "Timer \(headline)" : LockScreenPrivacy.timer
            if let end = timerEnd {
                return "\(name), ends at \(end.formatted(date: .omitted, time: .shortened))"
            }
            return name
        case .dose:
            let name = doseName ?? headline
            guard showsNames else { return LockScreenPrivacy.dose(name, at: doseTime, showsNames: false) }
            if let time = doseTime {
                return "Next dose: \(name) at \(time.formatted(date: .omitted, time: .shortened))"
            }
            return "Next dose: \(name)"
        }
    }
}
