import LeafyCore
import SwiftUI

/// Leafy's size, sounds and night-time nap, plus a gallery of Leafy's moods.
struct SettingsLeafyView: View {
    @Environment(AppSettings.self) private var settings
    @State private var replay: [LeafyMood: Int] = [:]

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Size", selection: $settings.leafySize) {
                    ForEach(LeafySize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(minHeight: LeafySpacing.target)
                HStack {
                    Spacer()
                    LeafySpriteView(mood: .idle, scale: settings.leafySize.scale, label: "Leafy at \(settings.leafySize.title.lowercased()) size")
                        .animation(LeafyMotion.reduced, value: settings.leafySize)
                    Spacer()
                }
                .frame(minHeight: 28 * LeafySize.large.scale + LeafySpacing.l)
            } header: {
                Text("Size on Today")
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                Toggle("Sleep at night", isOn: $settings.leafySleepsAtNight).tint(.lfAccentStrong)
            } footer: {
                Text("At night Leafy rests quietly and wakes up as soon as you talk to it.")
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: LeafySpacing.m)], spacing: LeafySpacing.l) {
                    ForEach(LeafyMood.allCases, id: \.self) { mood in
                        Button { replay[mood, default: 0] += 1 } label: {
                            VStack(spacing: LeafySpacing.xs) {
                                LeafySpriteView(mood: mood, scale: 2.5)
                                    .id(replay[mood, default: 0])
                                Text(SettingsLeafyView.moodName(mood))
                                    .font(.footnote)
                                    .foregroundStyle(Color.lfInkMuted)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, minHeight: LeafySpacing.target)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Leafy \(SettingsLeafyView.moodName(mood).lowercased())")
                        .accessibilityHint("Plays this mood again")
                    }
                }
                .padding(.vertical, LeafySpacing.s)
            } header: {
                Text("Meet Leafy's moods")
            } footer: {
                Text("Tap one to see it again. Leafy holds still when Reduce Motion is on.")
            }
            .listRowBackground(Color.lfSurface1)
        }
        .scrollContentBackground(.hidden)
        .leafyScreenBackground()
        .navigationTitle("Leafy")
        .navigationBarTitleDisplayMode(.inline)
    }

    static func moodName(_ mood: LeafyMood) -> String {
        switch mood {
        case .idle: return "Calm"
        case .greeting: return "Saying hello"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .working: return "Working"
        case .searching: return "Searching"
        case .speaking: return "Talking"
        case .writing: return "Writing"
        case .success: return "Done"
        case .error: return "Stuck"
        case .confirm: return "Checking with you"
        case .clap: return "Clapping"
        case .notify: return "Heads up"
        case .caring: return "Caring"
        case .celebrate: return "Celebrating"
        case .sleeping: return "Sleeping"
        case .yawning: return "Yawning"
        case .dragging: return "Being carried"
        case .dropped: return "Landing"
        }
    }
}

#Preview {
    NavigationStack { SettingsLeafyView() }.notesPreviewEnvironment()
}
