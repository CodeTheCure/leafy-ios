import SwiftUI

/// Leafy's segmented control. Unlike the system one it grows with large text, stacking the
/// choices at accessibility sizes.
struct LeafySegmentPicker<Item: CaseIterable & Identifiable & Hashable>: View where Item.AllCases: RandomAccessCollection {
    @Binding var selection: Item
    var symbol: (Item) -> String
    var title: (Item) -> String

    @Namespace private var thumb
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 2))
            : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(Item.allCases) { item in
                segment(item)
            }
        }
        .padding(3)
        .background(Color.lfGhost.opacity(0.7), in: RoundedRectangle(cornerRadius: LeafyRadius.control + 1, style: .continuous))
        .accessibilityRepresentation {
            Picker("Section", selection: $selection) {
                ForEach(Item.allCases) { item in
                    Text(title(item)).tag(item)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private func segment(_ item: Item) -> some View {
        let isSelected = item == selection
        return Button {
            withAnimation(LeafyMotion.standard(reduceMotion: reduceMotion || AppSettings.shared.reduceMotion)) {
                selection = item
            }
        } label: {
            Label(title(item), systemImage: symbol(item))
                .labelStyle(SegmentLabelStyle(isSelected: isSelected))
                .frame(maxWidth: .infinity, minHeight: LeafySpacing.target)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: LeafyRadius.control - 2, style: .continuous)
                            .fill(Color.lfSurface4)
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SegmentLabelStyle: LabelStyle {
    var isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        // Icon + word, then the word alone, then the icon alone — never a truncated word.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                configuration.icon.font(.footnote.weight(.semibold))
                configuration.title
            }
            configuration.title
            configuration.icon.font(.body.weight(.semibold))
        }
        .font(.lfCallout.weight(isSelected ? .semibold : .medium))
        .lineLimit(1)
        .foregroundStyle(isSelected ? Color.lfInk : Color.lfInkMuted)
        .padding(.horizontal, LeafySpacing.s)
    }
}
