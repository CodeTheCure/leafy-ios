import LeafyCore
import SwiftUI

/// Greeting, Leafy (mood from real events) and Leafy's one line. Waves once per day.
struct TodayHeader: View {
    var digest: TodayDigest
    var name: String

    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("today.lastGreetingDay") private var lastGreetingDay = ""
    @State private var isGreeting = false

    var body: some View {
        let cue = LeafyCue.pick(digest.cueContext(name: name, sleepAtNight: settings.leafySleepsAtNight))
        VStack(alignment: .leading, spacing: LeafySpacing.l) {
            TwoBeatHeadline(first: LeafyCue.greeting(for: digest.now, name: name) + ".",
                            second: digest.now.formatted(.dateTime.weekday(.wide).day().month(.wide)) + ".")
            VStack(spacing: LeafySpacing.m) {
                LeafySpriteView(mood: isGreeting ? .greeting : cue.mood, scale: settings.leafySize.scale,
                                onSettle: { _ in isGreeting = false })
                Text(cue.line)
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInkMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Leafy says: \(cue.line)")
        }
        .onAppear(perform: greetOncePerDay)
        .task(id: isGreeting) {
            // Fallback in case the sprite doesn't report settling (e.g. it was off screen).
            guard isGreeting else { return }
            try? await Task.sleep(for: .milliseconds(LeafyAnimations.duration(.greeting) + 200))
            isGreeting = false
        }
    }

    private func greetOncePerDay() {
        let today = LeafyDates.day(digest.now)
        guard lastGreetingDay != today else { return }
        lastGreetingDay = today
        // Under Reduce Motion Leafy holds still, so skip the wave.
        isGreeting = !(systemReduceMotion || settings.reduceMotion)
    }
}

/// Calm mode: the single next thing to do.
struct TodayNextThingCard: View {
    var digest: TodayDigest
    var onLogDose: (ScheduledDose) -> Void
    var onReminderDone: (Reminder) -> Void

    var body: some View {
        LeafyCard {
            Text("Next")
                .font(.lfMono)
                .foregroundStyle(Color.lfInkFaint)
                .accessibilityAddTraits(.isHeader)
            switch digest.nextThing {
            case .dose(let dose):
                thing(title: "\(dose.medicationName) \(dose.dose)".trimmingCharacters(in: .whitespaces),
                      detail: "\(TodayWording.when(dose.scheduledFor, now: digest.now)) · \(TodayWording.doseState(dose))",
                      symbol: "pills")
                if digest.canLogAsNext(dose) {
                    Button("Taken") { onLogDose(dose) }
                        .buttonStyle(.leafyInk)
                        .accessibilityLabel("Mark \(dose.medicationName) taken")
                }
            case .reminder(let reminder):
                thing(title: reminder.text, detail: TodayWording.when(reminder.dueAt, now: digest.now),
                      symbol: reminder.kind == .timer ? "timer" : "bell")
                Button("Done") { onReminderDone(reminder) }
                    .buttonStyle(.leafyInk)
                    .accessibilityLabel("Mark \(reminder.text) done")
            case .appointment(let appointment):
                NavigationLink(value: JournalRoute.appointment(appointment.id)) {
                    thing(title: appointment.title,
                          detail: [TodayWording.when(appointment.startsAt, now: digest.now), appointment.location]
                            .filter { !$0.isEmpty }.joined(separator: " · "),
                          symbol: "calendar")
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the appointment and its questions")
            case nil:
                Text("Nothing else is planned. Rest is good too.")
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func thing(title: String, detail: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            IconChip(systemName: symbol, tint: .lfAccent, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.lfTitle)
                    .foregroundStyle(Color.lfInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Next doses: due first, then the next day's. Tap or "Taken" logs; Skip in the context menu.
struct TodayDosesCard: View {
    var digest: TodayDigest
    var onLog: (ScheduledDose, DoseStatus) -> Void

    @Environment(AppModel.self) private var model

    var body: some View {
        LeafyCard {
            SectionHeader(title: "Next doses", subtitle: subtitle) {
                Button("See all") {
                    model.journalSection = .medications
                    model.selectedTab = .journal
                }
                .font(.lfCallout.weight(.medium))
                .buttonStyle(TextLinkButtonStyle())
                .accessibilityLabel("All medications")
                .accessibilityHint("Opens Journal, Medications")
            }
            let doses = digest.doseRows
            if doses.isEmpty {
                Label(digest.allDosesLogged ? "All of today's doses are logged." : "No more doses today.",
                      systemImage: digest.allDosesLogged ? "checkmark.circle" : "moon")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
            } else {
                VStack(spacing: 0) {
                    ForEach(doses) { dose in
                        MedicationDoseRow(dose: dose, now: digest.now,
                                          isActionable: digest.canLog(dose),
                                          onLog: { status in onLog(dose, status) })
                        if dose.id != doses.last?.id {
                            Divider().overlay(Color.lfHairline)
                        }
                    }
                }
            }
        }
    }

    private var subtitle: String? {
        guard digest.scheduledToday > 0 else { return nil }
        return "\(digest.takenToday) of \(digest.scheduledToday) taken today"
    }
}

/// The next appointment, its questions, and an inline "Add a question".
struct TodayAppointmentCard: View {
    var appointment: Appointment
    var now: Date

    @Environment(LeafyStore.self) private var store
    @State private var newQuestion = ""
    @FocusState private var isFocused: Bool

    private static let maxShown = 4

    var body: some View {
        LeafyCard {
            NavigationLink(value: JournalRoute.appointment(appointment.id)) {
                HStack(alignment: .top, spacing: LeafySpacing.m) {
                    AppointmentDateBadge(date: appointment.startsAt)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Next appointment")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.lfInkFaint)
                        Text(appointment.title)
                            .font(.lfHeadline)
                            .foregroundStyle(Color.lfInk)
                        Text(TodayWording.when(appointment.startsAt, now: now))
                            .font(.lfCallout)
                            .foregroundStyle(Color.lfInkMuted)
                        let place = [appointment.provider, appointment.location].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !place.isEmpty {
                            Text(place).font(.footnote).foregroundStyle(Color.lfInkMuted)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.lfInkFaint)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens questions and notes")

            VStack(alignment: .leading, spacing: LeafySpacing.s) {
                Text("Questions to ask")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.lfInkMuted)
                    .accessibilityAddTraits(.isHeader)
                if appointment.questions.isEmpty {
                    Text("None yet. Add what you want to ask, so you don't have to remember on the day.")
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(appointment.questions.prefix(Self.maxShown).enumerated()), id: \.offset) { _, question in
                    HStack(alignment: .firstTextBaseline, spacing: LeafySpacing.s) {
                        Image(systemName: "questionmark.bubble")
                            .font(.footnote)
                            .foregroundStyle(Color.lfAccent)
                            .accessibilityHidden(true)
                        Text(question)
                            .font(.lfCallout)
                            .foregroundStyle(Color.lfInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if appointment.questions.count > Self.maxShown {
                    Text("And \(appointment.questions.count - Self.maxShown) more")
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkFaint)
                }
                HStack(spacing: LeafySpacing.s) {
                    TextField("Add a question", text: $newQuestion, axis: .vertical)
                        .lineLimit(1...3)
                        .submitLabel(.done)
                        .focused($isFocused)
                        .onSubmit(add)
                        .journalFieldBackground()
                    Button("Add", action: add)
                        .buttonStyle(ChipButtonStyle())
                        .disabled(newQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Add question")
                }
            }
        }
    }

    private func add() {
        let text = newQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var next = store.item(Appointment.self, id: appointment.id) else { return }
        next.questions.append(text)
        next.updatedAt = Date()
        guard store.save(next) else { return }
        newQuestion = ""
        isFocused = false
        UIAccessibility.post(notification: .announcement, argument: "Question added.")
    }
}

/// Today's symptoms with severity, and the quick "Log a symptom".
struct TodaySymptomsCard: View {
    var symptoms: [SymptomLog]
    var onLog: () -> Void
    var onEdit: (SymptomLog) -> Void

    var body: some View {
        LeafyCard {
            SectionHeader(title: "Today's symptoms")
            if symptoms.isEmpty {
                Text("Nothing logged today.")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
            } else {
                VStack(spacing: 0) {
                    ForEach(symptoms) { log in
                        Button { onEdit(log) } label: {
                            HStack(spacing: LeafySpacing.m) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(log.symptom).font(.lfBody.weight(.medium)).foregroundStyle(Color.lfInk)
                                    Text(log.occurredAt.formatted(date: .omitted, time: .shortened))
                                        .font(.footnote).foregroundStyle(Color.lfInkMuted)
                                }
                                Spacer(minLength: LeafySpacing.s)
                                SeverityBadge(severity: log.severity)
                            }
                            .frame(minHeight: LeafySpacing.target)
                            .padding(.vertical, LeafySpacing.xs)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(log.symptom), \(log.severity) of 10, \(Severity.word(for: log.severity)), \(log.occurredAt.formatted(date: .omitted, time: .shortened))")
                        .accessibilityHint("Double-tap to edit")
                        .accessibilityAddTraits(.isButton)
                        if log.id != symptoms.last?.id {
                            Divider().overlay(Color.lfHairline)
                        }
                    }
                }
            }
            Button(action: onLog) {
                Label("Log a symptom", systemImage: "plus")
            }
            .buttonStyle(.leafyGhost)
        }
    }
}

/// Reminders due within a day; "Done" finishes them (daily ones roll to tomorrow).
struct TodayRemindersCard: View {
    var reminders: [Reminder]
    var now: Date
    var onDone: (Reminder) -> Void

    var body: some View {
        LeafyCard {
            SectionHeader(title: "Reminders")
            VStack(spacing: 0) {
                ForEach(reminders) { reminder in
                    HStack(spacing: LeafySpacing.m) {
                        IconChip(systemName: reminder.kind == .timer ? "timer" : "bell", tint: .lfInkMuted, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reminder.text)
                                .font(.lfBody)
                                .foregroundStyle(Color.lfInk)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(detail(reminder))
                                .font(.footnote)
                                .foregroundStyle(reminder.dueAt < now ? Color.lfWarn : Color.lfInkMuted)
                        }
                        Spacer(minLength: LeafySpacing.s)
                        Button("Done") { onDone(reminder) }
                            .buttonStyle(ChipButtonStyle())
                            .accessibilityLabel("Mark \(reminder.text) done")
                    }
                    .padding(.vertical, LeafySpacing.xs)
                    .accessibilityElement(children: .combine)
                    if reminder.id != reminders.last?.id {
                        Divider().overlay(Color.lfHairline)
                    }
                }
            }
        }
    }

    private func detail(_ reminder: Reminder) -> String {
        var text = TodayWording.when(reminder.dueAt, now: now)
        if reminder.dueAt < now { text = "Earlier · \(text)" }
        if reminder.repeatRule == .daily { text += " · every day" }
        return text
    }
}

/// A gentle, personal speech observation. Never a diagnosis.
struct TodayInsightCard: View {
    var text: String

    var body: some View {
        LeafyCard {
            HStack(alignment: .top, spacing: LeafySpacing.m) {
                IconChip(systemName: "waveform", tint: .lfInfo, size: 36)
                VStack(alignment: .leading, spacing: LeafySpacing.xs) {
                    Text("Your speech this week")
                        .font(.lfHeadline)
                        .foregroundStyle(Color.lfInk)
                    Text(text)
                        .font(.lfCallout)
                        .foregroundStyle(Color.lfInkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Not a diagnosis")
                        .font(.lfMono)
                        .foregroundStyle(Color.lfInkFaint)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
