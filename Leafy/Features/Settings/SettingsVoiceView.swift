import AVFoundation
import SwiftUI

/// How Leafy speaks and how long it waits for you to finish talking.
struct SettingsVoiceView: View {
    @Environment(AppSettings.self) private var settings
    @State private var speaker = SettingsSpeaker()

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("Speak replies out loud", isOn: $settings.speakReplies).tint(.lfAccentStrong)
                VStack(alignment: .leading, spacing: LeafySpacing.s) {
                    Text("Speaking speed").font(.lfBody)
                    Slider(value: $settings.speechRate, in: 0.3...0.6, step: 0.01) {
                        Text("Speaking speed")
                    } minimumValueLabel: {
                        Image(systemName: "tortoise").accessibilityLabel("Slower")
                    } maximumValueLabel: {
                        Image(systemName: "hare").accessibilityLabel("Faster")
                    }
                    .tint(.lfAccent)
                    .accessibilityValue(SettingsVoiceView.rateWord(settings.speechRate))
                }
                .padding(.vertical, LeafySpacing.xs)
                Picker("Voice", selection: $settings.voiceIdentifier) {
                    Text("iPhone default").tag("")
                    ForEach(SettingsVoiceView.voices(including: settings.voiceIdentifier), id: \.identifier) { voice in
                        Text(SettingsVoiceView.name(of: voice)).tag(voice.identifier)
                    }
                }
                Button {
                    if speaker.isSpeaking {
                        speaker.stop()
                    } else {
                        speaker.sample(rate: settings.speechRate, voiceIdentifier: settings.voiceIdentifier)
                    }
                } label: {
                    Label(speaker.isSpeaking ? "Stop sample" : "Hear a sample",
                          systemImage: speaker.isSpeaking ? "stop.fill" : "speaker.wave.2")
                        .frame(minHeight: LeafySpacing.target)
                }
            } header: {
                Text("Leafy's voice")
            } footer: {
                Text("More voices: Settings app → Accessibility → Spoken Content → Voices.")
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                VStack(alignment: .leading, spacing: LeafySpacing.s) {
                    HStack {
                        Text("Wait after you stop talking").font(.lfBody)
                        Spacer()
                        Text(SettingsVoiceView.seconds(settings.endOfSpeechSilence))
                            .font(.lfBody.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.lfAccent)
                    }
                    Slider(value: $settings.endOfSpeechSilence, in: AppSettings.silenceRange, step: 0.1) {
                        Text("Wait after you stop talking")
                    } minimumValueLabel: {
                        Text("1 s").font(.footnote)
                    } maximumValueLabel: {
                        Text("5 s").font(.footnote)
                    }
                    .tint(.lfAccent)
                    .accessibilityValue(SettingsVoiceView.seconds(settings.endOfSpeechSilence))
                    if settings.endOfSpeechSilence != AppSettings.defaultSilence {
                        Button("Use the default (\(SettingsVoiceView.seconds(AppSettings.defaultSilence)))") {
                            settings.endOfSpeechSilence = AppSettings.defaultSilence
                        }
                        .font(.lfCallout)
                        .buttonStyle(TextLinkButtonStyle())
                    }
                }
                .padding(.vertical, LeafySpacing.xs)
            } header: {
                Text("Listening")
            } footer: {
                Text("If Leafy stops listening while you're still finding the words, make this longer. Your speech is turned into text on your iPhone.")
            }
            .listRowBackground(Color.lfSurface1)
        }
        .scrollContentBackground(.hidden)
        .leafyScreenBackground()
        .navigationTitle("Voice")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Only a voice that is installed on this iPhone (or "" for the default) is ever saved.
            let valid = SettingsVoiceView.validIdentifier(settings.voiceIdentifier)
            if valid != settings.voiceIdentifier { settings.voiceIdentifier = valid }
        }
        .onDisappear { speaker.stop() }
    }

    /// "2.2 s"
    static func seconds(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(1)))) s"
    }

    static func rateWord(_ rate: Double) -> String {
        switch rate {
        case ..<0.4: return "Slow"
        case ..<0.5: return "Relaxed"
        case ..<0.55: return "Normal"
        default: return "Fast"
        }
    }

    /// Installed voices for the iPhone's language, best quality first (plus the chosen one, if it's
    /// for another language, so the picker never shows a blank).
    static func voices(including identifier: String = "") -> [AVSpeechSynthesisVoice] {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let installed = AVSpeechSynthesisVoice.speechVoices()
        var list = installed
            .filter { $0.language.hasPrefix(language) }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
        if !identifier.isEmpty, !list.contains(where: { $0.identifier == identifier }),
           let chosen = installed.first(where: { $0.identifier == identifier }) {
            list.insert(chosen, at: 0)
        }
        return list
    }

    /// The saved identifier if that voice is installed, otherwise "" (the iPhone default).
    static func validIdentifier(_ identifier: String) -> String {
        guard !identifier.isEmpty, AVSpeechSynthesisVoice(identifier: identifier) != nil else { return "" }
        return identifier
    }

    static func name(of voice: AVSpeechSynthesisVoice) -> String {
        let region = Locale.current.localizedString(forIdentifier: voice.language) ?? voice.language
        switch voice.quality {
        case .premium: return "\(voice.name) (premium) · \(region)"
        case .enhanced: return "\(voice.name) (enhanced) · \(region)"
        default: return "\(voice.name) · \(region)"
        }
    }
}

/// Plays the "Hear a sample" line with the chosen speed and voice.
@MainActor
@Observable
final class SettingsSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var isSpeaking = false
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()

    static let sampleLine = "Hi, I'm Leafy. This is how fast I'll talk. Take your time when you answer me."

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func sample(rate: Double, voiceIdentifier: String) {
        stop()
        let utterance = AVSpeechUtterance(string: Self.sampleLine)
        utterance.rate = Float(rate)
        utterance.voice = voiceIdentifier.isEmpty
            ? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
            : AVSpeechSynthesisVoice(identifier: voiceIdentifier)
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        isSpeaking = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}

#Preview {
    NavigationStack { SettingsVoiceView() }.notesPreviewEnvironment()
}
