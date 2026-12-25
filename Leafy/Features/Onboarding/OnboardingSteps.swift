import LeafyCore
import SwiftUI

// MARK: - 1. Welcome

struct OnboardingWelcomeStep: View {
    var next: () -> Void

    var body: some View {
        OnboardingStepLayout {
            HStack {
                Spacer()
                LeafySpriteView(mood: .greeting, scale: 5, label: "Leafy waving hello")
                Spacer()
            }
            .padding(.vertical, LeafySpacing.l)
            TwoBeatHeadline(first: "Hi, I'm Leafy.", second: "I help you remember the little things.")
            Text("Tell me about symptoms, medicines and appointments, and I'll keep track. Ask me anything about what you've saved.")
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text("Take your time. Nothing here is timed, and you can change everything later.")
                .font(.lfCallout)
                .foregroundStyle(Color.lfInkFaint)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button("Get started", action: next).buttonStyle(.leafyPrimary)
        }
    }
}

// MARK: - 2. Name

struct OnboardingNameStep: View {
    var next: () -> Void

    @Environment(LeafyStore.self) private var store
    @State private var name = ""
    @FocusState private var isFocused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        OnboardingStepLayout {
            LeafyPixelImage(pose: "hello-speech", scale: 3)
            TwoBeatHeadline(first: "What should I call you?", second: nil)
            Text("Just a first name is fine.")
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
            TextField("Your name", text: $name)
                .font(.lfTitle)
                .textContentType(.givenName)
                .textInputAutocapitalization(.words)
                .submitLabel(.continue)
                .focused($isFocused)
                .onSubmit(save)
                .padding(.horizontal, LeafySpacing.l)
                .frame(minHeight: 56)
                .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
                .accessibilityLabel("Your name")
        } actions: {
            Button("Continue", action: save)
                .buttonStyle(.leafyPrimary)
                .disabled(trimmed.isEmpty)
        }
        .onAppear {
            name = store.displayName
            isFocused = true
        }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        guard store.setName(trimmed) else { return }
        isFocused = false
        next()
    }
}

// MARK: - 3. Microphone + speech

struct OnboardingListeningStep: View {
    var next: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var state = OnboardingPermissions.listening()
    @State private var isAsking = false

    var body: some View {
        OnboardingStepLayout {
            LeafySpriteView(mood: .listening, scale: 3)
            TwoBeatHeadline(first: "Talk instead of typing.", second: "I'll listen.")
            OnboardingPoint(icon: "mic", text: "Leafy uses the microphone only while you talk to it.")
            OnboardingPoint(icon: "iphone", text: "Your voice is turned into text on this iPhone. The audio stays here.")
            OnboardingPoint(icon: "pause.circle", text: "Pause as long as you need. Leafy waits for you to finish.")
            OnboardingPermissionStatus(state: state, granted: "Microphone and speech are on.",
                                       denied: "Microphone or speech is off. You can still type to Leafy, or turn them on in the Settings app.")
        } actions: {
            switch state {
            case .granted:
                Button("Continue", action: next).buttonStyle(.leafyPrimary)
            case .denied:
                if let url = OnboardingPermissions.settingsURL {
                    Button("Open the Settings app") { openURL(url) }.buttonStyle(.leafyGhost)
                }
                Button("Continue", action: next).buttonStyle(.leafyPrimary)
            case .notAsked:
                Button(isAsking ? "Asking…" : "Allow microphone", action: ask)
                    .buttonStyle(.leafyPrimary)
                    .disabled(isAsking)
            }
        }
    }

    private func ask() {
        isAsking = true
        Task {
            state = await OnboardingPermissions.requestListening()
            isAsking = false
        }
    }
}

// MARK: - 4. Notifications

struct OnboardingNotificationsStep: View {
    var next: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var state: OnboardingPermissions.State = .notAsked
    @State private var isAsking = false

    var body: some View {
        OnboardingStepLayout {
            LeafyPixelImage(pose: "notification", scale: 3)
            TwoBeatHeadline(first: "Gentle reminders.", second: "Only when you want them.")
            OnboardingPoint(icon: "pills", text: "Medicine times, with Taken and Snooze right on the notification.")
            OnboardingPoint(icon: "calendar", text: "A nudge before appointments, with your questions ready.")
            OnboardingPoint(icon: "bell", text: "Reminders and timers you ask Leafy to set.")
            OnboardingPermissionStatus(state: state, granted: "Notifications are on.",
                                       denied: "Notifications are off. You can turn them on later in the Settings app.")
        } actions: {
            switch state {
            case .granted:
                Button("Continue", action: next).buttonStyle(.leafyPrimary)
            case .denied:
                if let url = OnboardingPermissions.settingsURL {
                    Button("Open the Settings app") { openURL(url) }.buttonStyle(.leafyGhost)
                }
                Button("Continue", action: next).buttonStyle(.leafyPrimary)
            case .notAsked:
                Button(isAsking ? "Asking…" : "Allow notifications", action: ask)
                    .buttonStyle(.leafyPrimary)
                    .disabled(isAsking)
            }
        }
        .task { state = await OnboardingPermissions.notifications() }
    }

    private func ask() {
        isAsking = true
        Task {
            state = await OnboardingPermissions.requestNotifications()
            isAsking = false
        }
    }
}

// MARK: - 5. AI

struct OnboardingAIStep: View {
    var next: () -> Void

    @Environment(AppSettings.self) private var settings
    @State private var refresh = 0

    var body: some View {
        OnboardingStepLayout {
            LeafySpriteView(mood: .thinking, scale: 3)
            TwoBeatHeadline(first: "Who should answer?", second: "On your iPhone is the default.")
            ForEach(AIProviderChoice.allCases) { choice in
                VStack(alignment: .leading, spacing: LeafySpacing.m) {
                    SettingsChoiceRow(title: choice == .onDevice ? "\(choice.title) (recommended)" : choice.title,
                                      detail: choice.detail, isSelected: settings.aiProvider == choice) {
                        settings.aiProvider = choice
                    }
                    if settings.aiProvider == choice {
                        if choice == .onDevice {
                            SettingsAIStatusRow(status: currentStatus)
                        } else {
                            SettingsKeyEditor(provider: choice) { refresh += 1 }
                        }
                    }
                }
                .padding(LeafySpacing.l)
                .background(settings.aiProvider == choice ? Color.lfSurface2 : Color.lfSurface1,
                            in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
            }
            Text("Keys stay on this iPhone, in the Keychain. Logging symptoms, doses and reminders works without any AI.")
                .font(.footnote)
                .foregroundStyle(Color.lfInkFaint)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button("Continue", action: next).buttonStyle(.leafyPrimary)
        }
    }

    private var currentStatus: AIStatus {
        _ = refresh
        return AIService.shared.status
    }
}

// MARK: - 6. Sign in & recovery key (optional)

struct OnboardingSyncStep: View {
    var next: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LeafySpacing.l) {
                LeafyPixelImage(pose: "got-mail", scale: 3)
                TwoBeatHeadline(first: "Use Leafy on your Mac too?", second: "Sync is optional.")
                Text("Sign in to keep your notes and journal in step with Leafy on your other devices. Everything is end-to-end encrypted with a recovery key only you have.")
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                SyncSetupView(onFinish: next)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, LeafySpacing.xl)
            .padding(.vertical, LeafySpacing.xl)
        }
    }
}

// MARK: - 7. Try it

struct OnboardingTryStep: View {
    var next: () -> Void

    static let example = "Hey, log a headache"

    @State private var isTrying = false
    @State private var didTry = false
    private var assistant: AssistantSession { .shared }

    var body: some View {
        OnboardingStepLayout {
            LeafySpriteView(mood: didTry ? assistant.mood : .idle, scale: 3)
            TwoBeatHeadline(first: "Try it.", second: "Say “\(Self.example)”.")
            Text("Tap the microphone and say it, or let Leafy type it for you.")
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button {
                    AppModel.shared.presentAssistant(listen: true)
                    didTry = true
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.largeTitle)
                        .foregroundStyle(Color.lfAccentInk)
                        .frame(width: 96, height: 96)
                        .background(Color.lfAccent, in: Circle())
                        .leafyIconInCircle()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Talk to Leafy")
                .accessibilityHint("Opens Leafy and starts listening")
                Spacer()
            }
            .padding(.vertical, LeafySpacing.m)
            if didTry && !assistant.reply.isEmpty {
                LeafyCard {
                    if !assistant.transcript.isEmpty {
                        Text("You said: “\(assistant.transcript)”")
                            .font(.lfCallout)
                            .foregroundStyle(Color.lfInkMuted)
                    }
                    Text(assistant.reply)
                        .font(.lfBody)
                        .foregroundStyle(Color.lfInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            Text("This adds a real headache entry to your journal. You can delete it later from Journal.")
                .font(.footnote)
                .foregroundStyle(Color.lfInkFaint)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            if didTry {
                Button("Continue", action: next).buttonStyle(.leafyPrimary)
            } else {
                Button(isTrying ? "Leafy is working…" : "Try it by typing", action: tryTyping)
                    .buttonStyle(.leafyPrimary)
                    .disabled(isTrying)
            }
        }
    }

    private func tryTyping() {
        isTrying = true
        Task {
            await assistant.submit(Self.example)
            isTrying = false
            didTry = true
        }
    }
}

// MARK: - 8. Done

struct OnboardingDoneStep: View {
    var finish: () -> Void

    @Environment(LeafyStore.self) private var store

    var body: some View {
        OnboardingStepLayout {
            HStack {
                Spacer()
                LeafySpriteView(mood: .celebrate, scale: 5, label: "Leafy celebrating")
                Spacer()
            }
            .padding(.vertical, LeafySpacing.l)
            TwoBeatHeadline(first: store.displayName.isEmpty ? "You're all set." : "You're all set, \(store.displayName).",
                            second: "I'm here whenever you need me.")
            Text("Tap Talk to Leafy on the Today screen, or use Siri: “Talk to Leafy”.")
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            NotADoctorFooter()
        } actions: {
            Button("Start using Leafy", action: finish).buttonStyle(.leafyPrimary)
        }
    }
}

// MARK: - Shared pieces

/// One reassuring point with an icon.
struct OnboardingPoint: View {
    var icon: String
    var text: String

    var body: some View {
        HStack(alignment: .top, spacing: LeafySpacing.m) {
            IconChip(systemName: icon, tint: .lfAccent)
            Text(text)
                .font(.lfBody)
                .foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The result of a permission request, in words (never colour alone).
struct OnboardingPermissionStatus: View {
    var state: OnboardingPermissions.State
    var granted: String
    var denied: String

    var body: some View {
        switch state {
        case .granted:
            Label(granted, systemImage: "checkmark.circle.fill")
                .font(.lfCallout)
                .foregroundStyle(Color.lfAccent)
        case .denied:
            Label(denied, systemImage: "info.circle")
                .font(.lfCallout)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
        case .notAsked:
            EmptyView()
        }
    }
}

#Preview("Try it") {
    OnboardingTryStep(next: {}).notesPreviewEnvironment()
}
