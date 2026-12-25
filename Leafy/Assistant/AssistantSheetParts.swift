import LeafyAssistantKit
import LeafyCore
import SwiftUI
import UIKit

/// Urgent advice, always at the top. Plain words; "Call 911" only in the US.
struct AssistantEmergencyCard: View {
    var advice: EmergencyAdvice

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: LeafySpacing.s) {
                Image(systemName: advice.kind == .selfHarm ? "heart.fill" : "cross.case.fill")
                    .foregroundStyle(Color.lfDanger)
                    .accessibilityHidden(true)
                Text(advice.title)
                    .font(.lfHeadline)
                    .foregroundStyle(Color.lfInk)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(advice.message)
                .font(.lfBody)
                .foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
            if let number = advice.emergencyNumber {
                Button { open("tel://\(number)") } label: {
                    Label("Call \(number)", systemImage: "phone.fill")
                }
                .buttonStyle(.leafyDanger)
                .accessibilityHint("Calls emergency services")
            } else {
                Label("Call your local emergency number", systemImage: "phone.fill")
                    .font(.lfHeadline)
                    .foregroundStyle(Color.lfDanger)
                    .frame(minHeight: LeafySpacing.target)
            }
            if let crisis = advice.crisisNumber {
                HStack(spacing: LeafySpacing.s) {
                    Button { open("tel://\(crisis)") } label: { Label("Call \(crisis)", systemImage: "phone") }
                        .buttonStyle(.leafy(.ghost))
                        .accessibilityHint("Calls the Suicide and Crisis Lifeline")
                    Button { open("sms:\(crisis)") } label: { Label("Text \(crisis)", systemImage: "message") }
                        .buttonStyle(.leafy(.ghost))
                        .accessibilityHint("Texts the Suicide and Crisis Lifeline")
                }
            }
        }
        .padding(LeafySpacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.lfDanger.opacity(0.14), in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous).strokeBorder(Color.lfDanger.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func open(_ link: String) {
        guard let url = URL(string: link) else { return }
        UIApplication.shared.open(url)
    }
}

/// "Call Maya Smith?" with the exact details and two clear buttons.
struct AssistantConfirmationCard: View {
    var request: AssistantConfirmationRequest
    var onConfirm: () -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            HStack(spacing: LeafySpacing.m) {
                IconChip(systemName: request.systemImage, tint: .lfAsk, size: 40)
                Text(request.title)
                    .font(.lfTitle)
                    .foregroundStyle(Color.lfInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(request.summary)
                .font(.lfBody)
                .foregroundStyle(Color.lfInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = request.detail, !detail.isEmpty {
                Text(detail)
                    .font(.lfBody)
                    .foregroundStyle(Color.lfInk)
                    .padding(LeafySpacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.lfSurface3, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
                    .textSelection(.enabled)
                    .accessibilityLabel("Exactly: \(detail)")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: LeafySpacing.m) { buttons }
                VStack(spacing: LeafySpacing.s) { buttons }
            }
        }
        .padding(LeafySpacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous).strokeBorder(Color.lfAsk.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var buttons: some View {
        Button("Cancel", action: onCancel)
            .buttonStyle(.leafyGhost)
            .accessibilityHint("Leafy won't do it")
        Button(request.confirmTitle, action: onConfirm)
            .buttonStyle(.leafyPrimary)
            .accessibilityLabel("\(request.confirmTitle). \(request.title)")
    }
}

/// "What Leafy heard": always visible, live while listening.
struct AssistantHeardCard: View {
    var transcript: String
    var isListening: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.s) {
            Text("What Leafy heard")
                .font(.lfMono)
                .textCase(.uppercase)
                .foregroundStyle(Color.lfInkFaint)
                .accessibilityAddTraits(.isHeader)
            Text(displayText)
                .font(.lfBody)
                .foregroundStyle(transcript.isEmpty ? Color.lfInkFaint : Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(LeafySpacing.l)
        .background(Color.lfSurface1, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(transcript.isEmpty ? "What Leafy heard: nothing yet" : "What Leafy heard: \(transcript)")
    }

    private var displayText: String {
        if !transcript.isEmpty { return "“\(transcript)”" }
        return isListening ? "Listening…" : "Nothing yet. Try “What's next?” or “Log a headache, it's a 4.”"
    }
}

/// Leafy's reply, plus any search results.
struct AssistantReplyCard: View {
    var reply: String
    var results: [AssistantResultItem]

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            Text(reply)
                .font(.lfBody.weight(.medium))
                .foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .accessibilityLabel("Leafy says: \(reply)")
            if !results.isEmpty {
                Divider().overlay(Color.lfHairline)
                ForEach(results.prefix(5)) { item in
                    HStack(alignment: .top, spacing: LeafySpacing.m) {
                        IconChip(systemName: item.systemImage, tint: .lfInkMuted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.lfCallout.weight(.semibold)).foregroundStyle(Color.lfInk)
                            Text(item.snippet).font(.footnote).foregroundStyle(Color.lfInkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(item.kind): \(item.title). \(item.snippet)")
                }
            }
        }
        .padding(LeafySpacing.l)
        .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.card, style: .continuous))
    }
}

/// Quick starts: some send right away, others fill the text field to finish.
struct AssistantSuggestionChips: View {
    struct Suggestion: Identifiable {
        var id: String { title }
        var title: String
        var systemImage: String
        /// Sent as is when true; otherwise `text` fills the field.
        var sendsNow: Bool
        var text: String
    }

    static let all = [
        Suggestion(title: "Log a symptom", systemImage: "heart.text.square", sendsNow: false, text: "Log a symptom: "),
        Suggestion(title: "What's next?", systemImage: "calendar", sendsNow: true, text: "What's next?"),
        Suggestion(title: "Add a note", systemImage: "note.text", sendsNow: false, text: "Add a note: "),
        Suggestion(title: "Set a reminder", systemImage: "bell", sendsNow: false, text: "Remind me to "),
    ]

    var onPick: (Suggestion) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            // One per row, so the words can wrap instead of being cut off.
            VStack(alignment: .leading, spacing: LeafySpacing.s) { chips }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: LeafySpacing.s) { chips }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: LeafySpacing.s)], spacing: LeafySpacing.s) { chips }
            }
        }
    }

    private var chips: some View {
        ForEach(Self.all) { suggestion in
            Button { onPick(suggestion) } label: {
                Label(suggestion.title, systemImage: suggestion.systemImage)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(ChipButtonStyle())
            .accessibilityHint(suggestion.sendsNow ? "Asks Leafy now" : "Starts the sentence in the text field")
        }
    }
}

/// Presents the share sheet for the visit summary.
struct AssistantActivityView: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
