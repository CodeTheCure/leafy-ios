import Foundation

/// What may be read on a locked phone. Names and details stay hidden until the person asks for them.
/// The choice lives in the app group so the widget extension sees it too.
enum LockScreenPrivacy {
    static let showNamesKey = "privacy.showNamesOnLockScreen"

    static var showsNames: Bool { AppGroup.defaults.bool(forKey: showNamesKey) }

    /// The medicine's name, or "Time for your 8:00 medicine".
    static func dose(_ name: String, at time: Date?, showsNames: Bool) -> String {
        guard !showsNames else { return name }
        guard let time else { return "Time for your medicine" }
        return "Time for your \(time.formatted(date: .omitted, time: .shortened)) medicine"
    }

    static let timer = "Your timer"
}

extension WidgetNextThing {
    func lockScreenTitle(showsNames: Bool) -> String {
        guard !showsNames else { return title }
        switch self {
        case .dose(let dose): return LockScreenPrivacy.dose(title, at: dose.scheduledFor, showsNames: false)
        case .reminder(let item): return item.isTimer ? LockScreenPrivacy.timer : "You have a reminder"
        case .appointment: return "You have an appointment"
        }
    }
}
