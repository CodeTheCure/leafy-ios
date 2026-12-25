import SwiftUI

/// Text size, calm mode, motion, theme and haptics.
struct SettingsAccessibilityView: View {
    @Environment(AppSettings.self) private var settings

    static let textSizes = ["Follow iPhone", "A little larger", "Larger", "Largest"]

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Text size", selection: $settings.textSizeBoost) {
                    ForEach(SettingsAccessibilityView.textSizes.indices, id: \.self) { index in
                        Text(SettingsAccessibilityView.textSizes[index]).tag(index)
                    }
                }
                Text("Leafy uses your iPhone's text size and adds this on top.")
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInkMuted)
                    .accessibilityLabel("Sample text. Leafy uses your iPhone's text size and adds this on top.")
            } header: {
                Text("Text")
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                Toggle(isOn: $settings.calmMode) {
                    SettingsToggleLabel(title: "Calm mode", detail: "Today shows only the Talk button and the next thing to do.")
                }
                .tint(.lfAccentStrong)
                Toggle(isOn: $settings.reduceMotion) {
                    SettingsToggleLabel(title: "Leafy holds still", detail: "No bobbing or blinking, even if your iPhone allows motion.")
                }
                .tint(.lfAccentStrong)
                Toggle(isOn: $settings.haptics) {
                    SettingsToggleLabel(title: "Haptics", detail: "A light tap when something is saved.")
                }
                .tint(.lfAccentStrong)
            } header: {
                Text("Calm")
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                Picker("Theme", selection: $settings.theme) {
                    ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Theme")
            }
            .listRowBackground(Color.lfSurface1)
        }
        .scrollContentBackground(.hidden)
        .leafyScreenBackground()
        .navigationTitle("Accessibility")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SettingsToggleLabel: View {
    var title: String
    var detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.lfBody).foregroundStyle(Color.lfInk)
            Text(detail).font(.footnote).foregroundStyle(Color.lfInkMuted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, LeafySpacing.xs)
    }
}

#Preview {
    NavigationStack { SettingsAccessibilityView() }.notesPreviewEnvironment()
}
