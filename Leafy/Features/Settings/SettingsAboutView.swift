import SwiftUI

/// Version, who makes Leafy, and the "not a doctor" note. Sample data only in debug builds.
struct SettingsAboutView: View {
    @Environment(LeafyStore.self) private var store

    var body: some View {
        Form {
            Section {
                VStack(spacing: LeafySpacing.m) {
                    LeafySpriteView(mood: .greeting, scale: 3, label: "Leafy waving")
                    Text("Leafy").font(.lfTitle).foregroundStyle(Color.lfInk)
                    Text("Version \(SettingsAboutView.version) (\(SettingsAboutView.build))")
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkMuted)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, LeafySpacing.l)
                .accessibilityElement(children: .combine)
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                Text("Leafy is made by Code the Cure, a nonprofit, for people living with chemo brain and the people who care for them.")
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: SettingsAboutView.website) {
                    Label("codethecure.org", systemImage: "safari").frame(minHeight: LeafySpacing.target)
                }
            } header: {
                Text("Code the Cure")
            }
            .listRowBackground(Color.lfSurface1)

            Section {
                Text("Leafy isn't a doctor. It helps you remember and organize things, but it can't diagnose or give medical advice. Check medical decisions with your care team. In an emergency, call your local emergency number.")
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Leafy isn't a doctor")
            }
            .listRowBackground(Color.lfSurface1)

            #if DEBUG
            Section {
                Button("Add sample data") {
                    SampleData.seed(store)
                    AppModel.shared.show("Sample data added.", kind: .success)
                }
                .frame(minHeight: LeafySpacing.target)
            } header: {
                Text("Developer")
            } footer: {
                Text("Debug builds only. Adds invented notes, medications and symptoms for testing.")
            }
            .listRowBackground(Color.lfSurface1)
            #endif
        }
        .scrollContentBackground(.hidden)
        .leafyScreenBackground()
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    static let website = URL(string: "https://codethecure.org")!

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }
}

#Preview {
    NavigationStack { SettingsAboutView() }.notesPreviewEnvironment()
}
