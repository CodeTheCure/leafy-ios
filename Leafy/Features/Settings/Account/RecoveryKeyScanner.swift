import AVFoundation
import LeafySync
import SwiftUI
import UIKit
import VisionKit

/// Camera sheet that reads a recovery-key QR code. VisionKit's `DataScannerViewController` when the
/// device supports it, otherwise AVFoundation metadata scanning. Only text that parses as a recovery
/// key is accepted; everything is read on this iPhone.
struct RecoveryKeyScanSheet: View {
    var onFound: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var access: Access = .checking
    @State private var notAKey = false

    private enum Access { case checking, granted, denied, unavailable }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                content
            }
            .safeAreaInset(edge: .bottom) { footer }
            .navigationTitle("Scan recovery key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { await checkAccess() }
    }

    @ViewBuilder
    private var content: some View {
        switch access {
        case .checking:
            ProgressView().tint(.white)
        case .granted:
            scanner
                .ignoresSafeArea(edges: .bottom)
                .accessibilityLabel("Camera viewfinder")
                .accessibilityHint("Point it at the recovery key QR code on your other device.")
        case .denied:
            message("Leafy can't use the camera. You can allow it in Settings, or type the key instead.",
                    actionTitle: "Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .unavailable:
            message("This device can't scan QR codes. Type the key instead.", actionTitle: nil, action: nil)
        }
    }

    @ViewBuilder
    private var scanner: some View {
        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
            RecoveryKeyDataScanner(onPayload: handle)
        } else {
            RecoveryKeyCameraScanner(onPayload: handle)
        }
    }

    private var footer: some View {
        Text(notAKey ? "That QR code isn't a Leafy recovery key. Try the one on your other device's Account & sync screen."
                     : "Point the camera at the QR code on your other device.")
            .font(.lfCallout)
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .padding(LeafySpacing.l)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.7))
            .accessibilityAddTraits(.updatesFrequently)
    }

    private func message(_ text: String, actionTitle: String?, action: (() -> Void)?) -> some View {
        VStack(spacing: LeafySpacing.l) {
            Image(systemName: "camera")
                .font(.largeTitle)
                .foregroundStyle(Color.white.opacity(0.7))
                .accessibilityHidden(true)
            Text(text)
                .font(.lfBody)
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.leafy(.ghost, fullWidth: false))
            }
        }
        .padding(LeafySpacing.xl)
    }

    private func handle(_ payload: String) {
        guard (try? RecoveryKey(text: payload)) != nil else {
            notAKey = true
            return
        }
        onFound(payload)
    }

    private func checkAccess() async {
        guard AVCaptureDevice.default(for: .video) != nil else {
            access = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .granted
        case .notDetermined:
            access = await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
        default:
            access = .denied
        }
    }
}

// MARK: - VisionKit

private struct RecoveryKeyDataScanner: UIViewControllerRepresentable {
    var onPayload: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                   qualityLevel: .balanced,
                                                   recognizesMultipleItems: false,
                                                   isHighFrameRateTrackingEnabled: false,
                                                   isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        context.coordinator.onPayload = onPayload
        if !controller.isScanning { try? controller.startScanning() }
    }

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onPayload: onPayload) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onPayload: (String) -> Void
        private var lastPayload: String?

        init(onPayload: @escaping (String) -> Void) {
            self.onPayload = onPayload
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems {
                guard case .barcode(let barcode) = item, let payload = barcode.payloadStringValue,
                      payload != lastPayload else { continue }
                lastPayload = payload
                onPayload(payload)
                return
            }
        }
    }
}

// MARK: - AVFoundation fallback

private struct RecoveryKeyCameraScanner: UIViewControllerRepresentable {
    var onPayload: (String) -> Void

    func makeUIViewController(context: Context) -> RecoveryKeyCameraViewController {
        let controller = RecoveryKeyCameraViewController()
        controller.onPayload = onPayload
        return controller
    }

    func updateUIViewController(_ controller: RecoveryKeyCameraViewController, context: Context) {
        controller.onPayload = onPayload
    }
}

final class RecoveryKeyCameraViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onPayload: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var lastPayload: String?
    private let sessionQueue = DispatchQueue(label: "org.codethecure.leafy.recoverykey.camera")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        previewLayer = preview
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let session = self.session
        sessionQueue.async { if !session.isRunning { session.startRunning() } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = self.session
        sessionQueue.async { if session.isRunning { session.stopRunning() } }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        for object in metadataObjects {
            guard let code = object as? AVMetadataMachineReadableCodeObject, code.type == .qr,
                  let payload = code.stringValue, payload != lastPayload else { continue }
            lastPayload = payload
            onPayload?(payload)
            return
        }
    }
}
