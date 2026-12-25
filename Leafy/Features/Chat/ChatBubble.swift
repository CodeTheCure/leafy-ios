import LeafyCore
import SwiftUI

/// One message: the person's on the right, Leafy's on the left with a tiny Leafy and source chips.
struct ChatBubble: View {
    var message: ChatMessage
    var onCitation: (Citation) -> Void

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: LeafySpacing.xxl)
                ChatBubbleText(text: message.content)
                    .padding(.horizontal, LeafySpacing.l)
                    .padding(.vertical, LeafySpacing.m)
                    .background(Color.lfSurface3, in: ChatBubbleShape(isUser: true))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("You: \(message.content)")
            }
        } else {
            ChatLeafyRow(pose: "smile") {
                VStack(alignment: .leading, spacing: LeafySpacing.s) {
                    ChatBubbleText(text: message.content)
                        .padding(.horizontal, LeafySpacing.l)
                        .padding(.vertical, LeafySpacing.m)
                        .background(Color.lfSurface1, in: ChatBubbleShape(isUser: false))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Leafy: \(message.content)")
                    if !message.citations.isEmpty {
                        ChatCitationChips(citations: message.citations, onTap: onCitation)
                    }
                }
            }
        }
    }
}

/// Leafy's side of the conversation: a small, still Leafy beside the content.
struct ChatLeafyRow<Content: View>: View {
    var pose: String = "smile"
    var mood: LeafyMood?
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: LeafySpacing.s) {
            Group {
                if let mood {
                    LeafySpriteView(mood: mood, scale: 1.25)
                } else {
                    LeafyPixelImage(pose: pose, scale: 1.25)
                }
            }
            .padding(.top, 2)
            .accessibilityHidden(true)
            content
            Spacer(minLength: LeafySpacing.l)
        }
    }
}

/// Message text with light Markdown (bold, italics), selectable. Links aren't tappable: a reply can
/// repeat text from a saved document, so its address is written out instead.
struct ChatBubbleText: View {
    var text: String

    var body: some View {
        Text(Self.attributed(text))
            .font(.lfBody)
            .foregroundStyle(Color.lfInk)
            .tint(Color.lfAccent)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                             failurePolicy: .returnPartiallyParsedIfPossible)
        return withoutLinks((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
    }

    private static func withoutLinks(_ text: AttributedString) -> AttributedString {
        text.runs.reduce(into: AttributedString()) { result, run in
            var piece = AttributedString(text[run.range])
            guard let link = run.link else { return result += piece }
            piece.link = nil
            result += piece
            let address = link.absoluteString
            if !String(piece.characters).contains(address) { result += AttributedString(" (\(address))") }
        }
    }
}

/// A rounded bubble with one slightly squarer corner toward the speaker.
struct ChatBubbleShape: Shape {
    var isUser: Bool

    func path(in rect: CGRect) -> Path {
        let big = LeafyRadius.card
        let small: CGFloat = 6
        let radii = RectangleCornerRadii(topLeading: isUser ? big : small, bottomLeading: big,
                                         bottomTrailing: big, topTrailing: isUser ? small : big)
        return UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: rect)
    }
}

/// Tappable source chips under a reply.
struct ChatCitationChips: View {
    var citations: [Citation]
    var onTap: (Citation) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.xs) {
            Text(citations.count == 1 ? "Source" : "Sources")
                .font(.footnote)
                .foregroundStyle(Color.lfInkFaint)
                .accessibilityHidden(true)
            ChatFlowLayout(spacing: LeafySpacing.s) {
                ForEach(citations) { citation in
                    Button { onTap(citation) } label: {
                        Label {
                            Text(citation.title).lineLimit(1)
                        } icon: {
                            Image(systemName: ChatPrompt.kindIcon(citation.kind))
                        }
                    }
                    .buttonStyle(ChipButtonStyle())
                    .accessibilityLabel("Source: \(ChatPrompt.kindLabel(citation.kind)), \(citation.title)")
                    .accessibilityHint("Shows what Leafy used")
                }
            }
        }
    }
}

/// Wraps chips onto as many lines as needed (works at every text size).
struct ChatFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews: subviews, width: width)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let itemWidth = min(size.width, width)
            let needed = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
