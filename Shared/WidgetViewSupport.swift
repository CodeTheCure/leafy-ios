import LeafyCore
import SwiftUI
import WidgetKit

// Shared by the widget extension and the app's widget gallery.

// MARK: - Leafy, aware of the widget rendering mode

/// Leafy drawn pixel-crisp. Full colour on the Home Screen; on the Lock Screen and in tinted /
/// clear Home Screens (accented, vibrant) a white luminance-mapped version so the face still reads
/// when the system recolours it.
struct WidgetLeafyImage: View {
    var pose: String
    /// Points per Leafy pixel (2 → 48 × 56 pt).
    var scale: CGFloat
    /// Spoken description; nil hides Leafy from VoiceOver.
    var label: String?

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        Group {
            if renderingMode == .fullColor {
                LeafyPixelImage(pose: pose, scale: scale)
            } else {
                monochrome
            }
        }
        .frame(width: 24 * scale, height: 28 * scale)
        .accessibilityElement()
        .accessibilityLabel(label ?? "")
        .accessibilityHidden(label == nil)
    }

    @ViewBuilder
    private var monochrome: some View {
        if let image = LeafyRenderer.image(pose: pose, scale: 8, palette: Self.luminancePalette,
                                           paletteKey: "widget-luminance") {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.none)
                .antialiased(false)
                .widgetAccentable()
        } else {
            Color.clear
        }
    }

    /// White everywhere, alpha from the original colour's brightness: body bright, outline and
    /// eyes faint, so features survive monochrome tinting.
    static let luminancePalette: LeafyRenderer.Palette = PosePack.shared.palette.mapValues(luminanceWhite)

    private static func luminanceWhite(_ color: RGBA8) -> RGBA8 {
        guard color.a >= 128 else { return RGBA8(r: 255, g: 255, b: 255, a: 0) }
        let red: Double = 0.2126 * Double(color.r)
        let green: Double = 0.7152 * Double(color.g)
        let blue: Double = 0.0722 * Double(color.b)
        let luminance: Double = (red + green + blue) / 255
        let alpha: Double = min(1, max(0, (luminance - 0.1) * 1.25))
        return RGBA8(r: 255, g: 255, b: 255, a: UInt8((alpha * 255).rounded()))
    }
}

// MARK: - Formatting

enum WidgetFormat {
    /// "8:00 PM"
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// "8:00 PM", "Tomorrow 8:00 PM" or "Fri 10:30 AM".
    static func dayAndTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return time(date) }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow \(time(date))"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    /// Calm status line for a dose: "Due now", "Due at 8:00 PM", "Not logged yet", "Taken".
    static func doseStatus(_ dose: WidgetSnapshot.Dose, now: Date) -> String {
        switch dose.state {
        case .due: return dose.scheduledFor <= now ? "Due since \(time(dose.scheduledFor))" : "Due at \(time(dose.scheduledFor))"
        case .upcoming: return dayAndTime(dose.scheduledFor, now: now)
        case .taken: return "Taken"
        case .skipped: return "Skipped"
        case .notLogged: return "Not logged yet"
        }
    }
}

// MARK: - Deep links

enum WidgetLinks {
    static let today = URL(string: "leafy://today")!
    static let talk = URL(string: "leafy://talk")!
    static let medications = URL(string: "leafy://journal/medications")!
    static let appointments = URL(string: "leafy://journal/appointments")!
    static let notes = URL(string: "leafy://notes/reminders")!
}

// MARK: - "The next thing" (what the small widget leads with)

enum WidgetNextThing: Hashable {
    case dose(WidgetSnapshot.Dose)
    case reminder(WidgetSnapshot.ReminderItem)
    case appointment(WidgetSnapshot.AppointmentItem)

    /// A due dose first; otherwise whichever of dose, reminder or appointment (within a day) is soonest.
    static func pick(from snapshot: WidgetSnapshot, now: Date) -> WidgetNextThing? {
        if let dose = snapshot.nextDose, dose.state == .due { return .dose(dose) }
        var candidates: [(Date, WidgetNextThing)] = []
        if let dose = snapshot.nextDose { candidates.append((dose.scheduledFor, .dose(dose))) }
        if let reminder = snapshot.nextReminder { candidates.append((reminder.dueAt, .reminder(reminder))) }
        if let appointment = snapshot.nextAppointment,
           appointment.startsAt <= now.addingTimeInterval(24 * 60 * 60) {
            candidates.append((max(appointment.startsAt, now), .appointment(appointment)))
        }
        return candidates.min { $0.0 < $1.0 }?.1
    }

    var symbol: String {
        switch self {
        case .dose: return "pills.fill"
        case .reminder(let item): return item.isTimer ? "timer" : "bell.fill"
        case .appointment: return "calendar"
        }
    }

    var kindTitle: String {
        switch self {
        case .dose(let dose): return dose.state == .due ? "Dose due" : "Next dose"
        case .reminder(let item): return item.isTimer ? "Timer" : "Reminder"
        case .appointment: return "Appointment"
        }
    }

    var title: String {
        switch self {
        case .dose(let dose): return dose.displayName
        case .reminder(let item): return item.text
        case .appointment(let item): return item.title
        }
    }

    var date: Date {
        switch self {
        case .dose(let dose): return dose.scheduledFor
        case .reminder(let item): return item.dueAt
        case .appointment(let item): return item.startsAt
        }
    }

    func subtitle(now: Date) -> String {
        switch self {
        case .dose(let dose): return WidgetFormat.doseStatus(dose, now: now)
        case .reminder(let item): return WidgetFormat.dayAndTime(item.dueAt, now: now)
        case .appointment(let item): return WidgetFormat.dayAndTime(item.startsAt, now: now)
        }
    }

    var url: URL {
        switch self {
        case .dose: return WidgetLinks.medications
        case .reminder: return WidgetLinks.notes
        case .appointment: return WidgetLinks.appointments
        }
    }
}

extension WidgetSnapshot {
    /// The dose most recently marked taken around now (confirmation after tapping "Taken").
    func recentlyTaken(at date: Date) -> Dose? {
        doses
            .filter { $0.logStatus == .taken
                && $0.scheduledFor >= date.addingTimeInterval(-3 * 60 * 60)
                && $0.scheduledFor <= date.addingTimeInterval(DoseSchedule.dueLead) }
            .max { $0.scheduledFor < $1.scheduledFor }
    }
}

// MARK: - Buttons

/// Pill button style for widget buttons (accent fill for the one primary action, ghost otherwise).
struct WidgetPillStyle: ButtonStyle {
    var prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .frame(minHeight: LeafySpacing.target)
            .foregroundStyle(prominent ? Color.lfAccentInk : Color.lfInk)
            .background(prominent ? Color.lfAccent : Color.lfGhost, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
