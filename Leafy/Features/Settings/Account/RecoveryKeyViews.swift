import CoreImage
import CoreImage.CIFilterBuiltins
import LeafySync
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// QR code of the grouped key text, drawn pixel-crisp.
enum RecoveryKeyQRCode {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

struct RecoveryKeyQRView: View {
    var key: RecoveryKey
    var size: CGFloat = 200

    var body: some View {
        Group {
            if let image = RecoveryKeyQRCode.image(for: key.text) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(LeafySpacing.m)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
            } else {
                Image(systemName: "qrcode")
                    .font(.largeTitle)
                    .foregroundStyle(Color.lfInkFaint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("QR code of your recovery key")
        .accessibilityHint("Scan it from Leafy on your other device to unlock sync there.")
    }
}

/// The key, large and monospaced, selectable, three groups per line.
struct RecoveryKeyTextView: View {
    var key: RecoveryKey

    private var lines: String {
        stride(from: 0, to: key.groups.count, by: 3)
            .map { key.groups[$0..<min($0 + 3, key.groups.count)].joined(separator: "-") }
            .joined(separator: "\n")
    }

    var body: some View {
        Text(lines)
            .font(.system(.title2, design: .monospaced).weight(.semibold))
            .foregroundStyle(Color.lfInk)
            .multilineTextAlignment(.center)
            .lineSpacing(6)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity)
            .padding(.vertical, LeafySpacing.l)
            .padding(.horizontal, LeafySpacing.s)
            .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
            .accessibilityLabel("Recovery key: \(Self.spoken(key))")
    }

    /// Group by group, character by character, so VoiceOver reads "4 0 G J" rather than a word.
    static func spoken(_ key: RecoveryKey) -> String {
        key.groups.map { $0.map(String.init).joined(separator: " ") }.joined(separator: ", ")
    }
}

/// A plain-text file for "Save to Files".
struct RecoveryKeyTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String

    init(key: RecoveryKey, now: Date = Date()) {
        text = RecoveryKeyTextDocument.contents(for: key, now: now)
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.text = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }

    static func contents(for key: RecoveryKey, now: Date) -> String {
        """
        Leafy recovery key

        \(key.text)

        This key unlocks your Leafy data on a new device. Keep it somewhere safe and private.
        We can't recover it for you. Anyone with this key and your account could read your synced data.

        Saved \(now.formatted(date: .long, time: .omitted)).
        """
    }
}

/// What gets printed: white paper, black text, the QR code.
struct RecoveryKeyPrintPage: View {
    var key: RecoveryKey

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Leafy recovery key")
                .font(.system(size: 28, weight: .semibold))
            Text(key.text)
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
            if let image = RecoveryKeyQRCode.image(for: key.text) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 220, height: 220)
            }
            Text("This key unlocks your Leafy data on a new device. Keep this page somewhere safe and private. We can't recover the key for you.")
                .font(.system(size: 14))
        }
        .foregroundStyle(Color.black)
        .padding(48)
        .frame(width: 612, alignment: .leading)
        .background(Color.white)
    }
}

enum RecoveryKeyPrinter {
    @MainActor
    static func print(_ key: RecoveryKey) {
        let renderer = ImageRenderer(content: RecoveryKeyPrintPage(key: key))
        renderer.scale = 3
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = "Leafy recovery key"
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        if let image = renderer.uiImage {
            controller.printingItem = image
        } else {
            controller.printFormatter = UISimpleTextPrintFormatter(text: RecoveryKeyTextDocument.contents(for: key, now: Date()))
        }
        controller.present(animated: true)
    }

    static var isAvailable: Bool { UIPrintInteractionController.isPrintingAvailable }
}
