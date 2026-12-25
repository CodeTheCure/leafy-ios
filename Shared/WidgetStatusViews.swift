import LeafyCore
import SwiftUI
import WidgetKit

// The status widget's content views, one per family. Pure SwiftUI over a `WidgetSnapshot`, so the
// widget extension and the app's widget gallery (`WidgetGalleryView`) draw exactly the same thing.
// WidgetKit modifiers used here (`widgetURL`, `widgetAccentable`) are inert inside the app.

/// What one status-widget entry shows: the snapshot evaluated at `date`.
struct WidgetStatusContent: Hashable {
    let date: Date
    /// Evaluated at `date`.
    let snapshot: WidgetSnapshot
    /// False until the app has written a snapshot (fresh install).
    let hasData: Bool
}

// MARK: - Small

struct WidgetStatusSmallView: View {
    let entry: WidgetStatusContent

    private var snapshot: WidgetSnapshot { entry.snapshot }
    private var next: WidgetNextThing? { WidgetNextThing.pick(from: snapshot, now: entry.date) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetLeafyImage(pose: WidgetLeafyPose.pose(for: snapshot.cue.mood), scale: 1.75,
                             label: WidgetLeafyPose.label(for: snapshot.cue.mood))
            Text(snapshot.greeting)
                .font(.caption)
                .foregroundStyle(Color.lfInkMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if let next {
                VStack(alignment: .leading, spacing: 2) {
                    Label(next.kindTitle, systemImage: next.symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.lfAccent)
                        .widgetAccentable()
                    Text(next.title)
                        .font(.headline)
                        .foregroundStyle(Color.lfInk)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text(next.subtitle(now: entry.date))
                        .font(.caption)
                        .foregroundStyle(Color.lfInkMuted)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .privacySensitive()
            } else {
                Text(entry.hasData ? snapshot.cue.line : "Open Leafy to get started.")
                    .font(.subheadline)
                    .foregroundStyle(Color.lfInk)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(next?.url ?? WidgetLinks.today)
    }
}

// MARK: - Medium

struct WidgetStatusMediumView: View {
    let entry: WidgetStatusContent

    private var snapshot: WidgetSnapshot { entry.snapshot }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                WidgetLeafyImage(pose: WidgetLeafyPose.pose(for: snapshot.cue.mood), scale: 2.25,
                                 label: WidgetLeafyPose.label(for: snapshot.cue.mood))
                Text(entry.hasData ? snapshot.cue.line : "Open Leafy to get started.")
                    .font(.caption)
                    .foregroundStyle(Color.lfInkMuted)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .privacySensitive()
            }
            .frame(width: 92, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                Text(snapshot.greeting)
                    .font(.caption)
                    .foregroundStyle(Color.lfInkMuted)
                    .lineLimit(1)
                Link(destination: WidgetLinks.medications) { doseSection }
                    .privacySensitive()
                secondaryLine
                    .privacySensitive()
                Spacer(minLength: 4)
                buttons
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .widgetURL(WidgetLinks.today)
    }

    @ViewBuilder
    private var doseSection: some View {
        if let dose = snapshot.nextDose {
            VStack(alignment: .leading, spacing: 1) {
                Label(dose.state == .due ? "Dose due" : "Next dose", systemImage: "pills.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.lfAccent)
                    .widgetAccentable()
                Text(dose.displayName)
                    .font(.headline)
                    .foregroundStyle(Color.lfInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(WidgetFormat.doseStatus(dose, now: entry.date))
                    .font(.caption)
                    .foregroundStyle(Color.lfInkMuted)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } else if let taken = snapshot.recentlyTaken(at: entry.date) {
            Label("Logged \(taken.displayName)", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.lfAccent)
                .lineLimit(2)
                .widgetAccentable()
        } else {
            Text(snapshot.doses.isEmpty ? "No medicines added yet." : "No doses due right now.")
                .font(.subheadline)
                .foregroundStyle(Color.lfInk)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var secondaryLine: some View {
        if let reminder = snapshot.nextReminder {
            Label("\(reminder.text) · \(WidgetFormat.dayAndTime(reminder.dueAt, now: entry.date))",
                  systemImage: reminder.isTimer ? "timer" : "bell")
                .font(.caption)
                .foregroundStyle(Color.lfInkMuted)
                .lineLimit(1)
        } else if let appointment = snapshot.nextAppointment {
            Label("\(appointment.title) · \(WidgetFormat.dayAndTime(appointment.startsAt, now: entry.date))",
                  systemImage: "calendar")
                .font(.caption)
                .foregroundStyle(Color.lfInkMuted)
                .lineLimit(1)
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if let dose = snapshot.doseToMark {
                Button(intent: MarkDoseTakenIntent(medicationId: dose.medicationId, scheduledFor: dose.scheduledFor)) {
                    Label("Taken", systemImage: "checkmark")
                }
                .buttonStyle(WidgetPillStyle(prominent: true))
                .accessibilityLabel("Mark \(dose.displayName) taken")
                Button(intent: OpenLeafyAssistantIntent()) {
                    Label("Talk", systemImage: "mic.fill")
                }
                .buttonStyle(WidgetPillStyle(prominent: false))
                .accessibilityLabel("Talk to Leafy")
            } else {
                Button(intent: OpenLeafyAssistantIntent()) {
                    Label("Talk to Leafy", systemImage: "mic.fill")
                }
                .buttonStyle(WidgetPillStyle(prominent: true))
            }
        }
    }
}

// MARK: - Lock Screen (accessory)

struct WidgetStatusCircularView: View {
    let entry: WidgetStatusContent
    /// The ring fills over this window before a dose.
    static let ringWindow: TimeInterval = 6 * 60 * 60
    var showsNames = LockScreenPrivacy.showsNames

    var body: some View {
        if let dose = entry.snapshot.nextDose {
            Group {
                if dose.state == .due {
                    ZStack {
                        AccessoryWidgetBackground()
                        VStack(spacing: 0) {
                            Image(systemName: "pills.fill").font(.body)
                            Text("Due").font(.caption2.weight(.semibold))
                        }
                    }
                } else {
                    ProgressView(timerInterval: dose.scheduledFor.addingTimeInterval(-Self.ringWindow)...dose.scheduledFor,
                                 countsDown: false) {
                        Image(systemName: "pills.fill")
                    } currentValueLabel: {
                        Text(dose.scheduledFor, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                            .font(.caption.monospacedDigit())
                    }
                    .progressViewStyle(.circular)
                }
            }
            .widgetAccentable()
            .accessibilityLabel("Next dose: \(LockScreenPrivacy.dose(dose.displayName, at: dose.scheduledFor, showsNames: showsNames)), \(WidgetFormat.doseStatus(dose, now: entry.date))")
            .privacySensitive()
            .widgetURL(WidgetLinks.medications)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                WidgetLeafyImage(pose: WidgetLeafyPose.pose(for: entry.snapshot.cue.mood), scale: 1.5,
                                 label: WidgetLeafyPose.label(for: entry.snapshot.cue.mood))
            }
            .widgetURL(WidgetLinks.today)
        }
    }
}

struct WidgetStatusRectangularView: View {
    let entry: WidgetStatusContent
    var showsNames = LockScreenPrivacy.showsNames

    var body: some View {
        let next = WidgetNextThing.pick(from: entry.snapshot, now: entry.date)
        Group {
            if let next {
                VStack(alignment: .leading, spacing: 0) {
                    Label("\(next.kindTitle) · \(WidgetFormat.time(next.date))", systemImage: next.symbol)
                        .font(.caption.weight(.semibold))
                        .widgetAccentable()
                        .lineLimit(1)
                    Text(next.lockScreenTitle(showsNames: showsNames))
                        .font(.headline)
                        .lineLimit(showsNames ? 1 : 2)
                        .minimumScaleFactor(0.8)
                        .privacySensitive()
                    if case .dose(let dose) = next {
                        Text(WidgetFormat.doseStatus(dose, now: entry.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            } else {
                HStack(spacing: 6) {
                    WidgetLeafyImage(pose: WidgetLeafyPose.pose(for: entry.snapshot.cue.mood), scale: 1.5, label: nil)
                    Text(entry.hasData ? entry.snapshot.cue.line : "Open Leafy to get started.")
                        .font(.caption)
                        .lineLimit(3)
                        .privacySensitive()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .widgetURL(next?.url ?? WidgetLinks.today)
    }
}

struct WidgetStatusInlineView: View {
    let entry: WidgetStatusContent
    var showsNames = LockScreenPrivacy.showsNames

    var body: some View {
        let next = WidgetNextThing.pick(from: entry.snapshot, now: entry.date)
        Group {
            if let next {
                Label(Self.line(next, showsNames: showsNames), systemImage: next.symbol)
                    .privacySensitive()
            } else {
                Label(entry.hasData ? entry.snapshot.cue.line : "Leafy", systemImage: "leaf")
                    .privacySensitive()
            }
        }
        .widgetURL(next?.url ?? WidgetLinks.today)
    }

    static func line(_ next: WidgetNextThing, showsNames: Bool) -> String {
        let time = WidgetFormat.time(next.date)
        if showsNames { return "Next: \(shortTitle(next)) \(time)" }
        // The generic dose line already says the time.
        if case .dose = next { return next.lockScreenTitle(showsNames: false) }
        return "\(next.lockScreenTitle(showsNames: false)) \(time)"
    }

    /// Inline space is tiny: medication name without the dose.
    static func shortTitle(_ next: WidgetNextThing) -> String {
        if case .dose(let dose) = next { return dose.name }
        return next.title
    }
}
