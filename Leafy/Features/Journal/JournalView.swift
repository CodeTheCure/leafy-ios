import LeafyCore
import SwiftUI

/// Journal: Symptoms, Medications and Appointments behind one calm segmented control (bound to
/// `AppModel.journalSection` so deep links land on the right section), the talk mic, and the
/// visit summary in the toolbar.
struct JournalView: View {
    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model

    @State private var undo: MedicationUndo?
    @State private var isShowingSummary = false
    @State private var logCount = 0

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.journalPath) {
            TimelineView(.everyMinute) { context in
                ScrollView {
                    VStack(alignment: .leading, spacing: LeafySpacing.xl) {
                        JournalSectionPicker(selection: $model.journalSection)
                        section(now: context.date)
                    }
                    .padding(.horizontal, LeafySpacing.l)
                    .padding(.top, LeafySpacing.s)
                    .padding(.bottom, LeafySpacing.xxl)
                }
                .refreshable { await SyncService.shared.syncNow() }
            }
            .leafyScreenBackground()
            .navigationTitle("Journal")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        isShowingSummary = true
                    } label: {
                        Image(systemName: "doc.richtext")
                            .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
                    }
                    .accessibilityLabel("Visit summary")
                    .accessibilityHint("Two weeks of symptoms and medicines to share with your care team")
                }
                TalkToLeafyToolbarItem()
            }
            .journalDestinations()
            .safeAreaInset(edge: .bottom) {
                if let undo, model.journalSection == .medications {
                    MedicationUndoBanner(undo: undo, onUndo: {
                        self.undo = MedicationDoseActions.undo(undo, store: store)
                    }, onDismiss: { self.undo = nil })
                }
            }
        }
        .sheet(isPresented: $isShowingSummary) {
            VisitSummarySheet().leafySheetRoot()
        }
        .leafyHaptic(logCount)
        .onChange(of: undo) { _, newValue in if newValue != nil { logCount += 1 } }
        .onChange(of: model.journalSection) { _, _ in undo = nil }
    }

    @ViewBuilder private func section(now: Date) -> some View {
        switch model.journalSection {
        case .symptoms:
            SymptomsSection(now: now)
        case .medications:
            MedicationsSection(now: now, undo: $undo)
        case .appointments:
            AppointmentsSection(now: now, onShowSummary: { isShowingSummary = true })
        }
    }
}

/// The Journal's three sections.
struct JournalSectionPicker: View {
    @Binding var selection: JournalSection

    var body: some View {
        LeafySegmentPicker(selection: $selection, symbol: Self.symbol, title: Self.shortTitle)
            .accessibilityLabel("Journal section")
    }

    static func shortTitle(_ section: JournalSection) -> String {
        switch section {
        case .symptoms: return "Symptoms"
        case .medications: return "Medicines"
        case .appointments: return "Visits"
        }
    }

    static func symbol(_ section: JournalSection) -> String {
        switch section {
        case .symptoms: return "waveform.path.ecg"
        case .medications: return "pills"
        case .appointments: return "calendar"
        }
    }
}

#Preview("Journal") {
    let store = LeafyStore(inMemory: true)
    SampleData.seed(store)
    return JournalView()
        .environment(store)
        .environment(AppModel.shared)
        .environment(AppSettings.shared)
        .preferredColorScheme(.dark)
}
