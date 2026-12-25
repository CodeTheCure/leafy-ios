import SwiftUI
import UIKit
import Vision
import VisionKit

/// The system document camera (VisionKit). Pages come back as images; nothing leaves the iPhone.
struct MemoryDocumentScannerView: UIViewControllerRepresentable {
    var onFinish: ([UIImage]) -> Void
    var onCancel: () -> Void
    var onError: (Error) -> Void

    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: MemoryDocumentScannerView

        init(parent: MemoryDocumentScannerView) {
            self.parent = parent
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let pages = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            parent.onFinish(pages)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.onError(error)
        }
    }
}

/// On-device text recognition (Vision, accurate) for scanned pages.
enum MemoryOCR {
    enum OCRError: LocalizedError {
        case noText

        var errorDescription: String? {
            "Leafy couldn't find any words on that scan. Try again with more light, holding the page flat."
        }
    }

    /// Text of every page in order, pages separated by a blank line. Runs off the main thread.
    static func recognize(_ images: [UIImage]) async throws -> String {
        let cgImages = images.compactMap(\.cgImage)
        let text = try await Task.detached(priority: .userInitiated) {
            try cgImages.map(MemoryOCR.recognizePage).filter { !$0.isEmpty }.joined(separator: "\n\n")
        }.value
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw OCRError.noText }
        return text
    }

    static func recognizePage(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }

    /// "Scan 26 Nov 2026"
    static func defaultName(now: Date = Date()) -> String {
        "Scan \(now.formatted(.dateTime.day().month(.abbreviated).year()))"
    }
}
