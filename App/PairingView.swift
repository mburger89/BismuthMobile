import AVFoundation
import BismuthMobileKit
import SwiftUI
import VisionKit

/// Not paired: scan the code on the Mac with the camera, or paste its link.
struct PairingView: View {
    @Environment(AppState.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var pasted = ""
    @State private var access = PairingView.cameraAccess()
    @State private var showCamera = false
    @State private var scannerFailed = false

    private var isPairing: Bool { app.pairing.isPairing }
    private var offer: ScanOffer {
        ScanOffer(supported: DataScannerViewController.isSupported, access: access, failed: scannerFailed)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Pair with your Mac").font(.largeTitle.bold())
                Text("Open Bismuth on your Mac and show the pairing code.")
                    .foregroundStyle(.secondary)
                scanning
                if let error = app.pairing.error {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Paste pairing link").font(.headline)
                    TextField("bismuth-pair://…", text: $pasted, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await app.pairing.pair(link: pasted) }
                    } label: {
                        // Without a camera button this is the only place to show that pairing runs.
                        Text(isPairing && !offer.offersCamera ? "Pairing…" : "Pair").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isPairing)
                }
            }
            .padding()
        }
        // The person may have changed the permission in Settings.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { access = Self.cameraAccess() }
        }
        .fullScreenCover(isPresented: $showCamera) {
            PairingCameraView { link in
                showCamera = false
                Task { await app.pairing.pair(link: link) }
            } onFailure: {
                showCamera = false
                scannerFailed = true
            } onCancel: {
                showCamera = false
            }
        }
    }

    @ViewBuilder private var scanning: some View {
        switch offer {
        case .camera, .cameraFailed:
            if offer == .cameraFailed {
                hint("The camera couldn't start. Try again, or paste the pairing link.")
            }
            Button {
                Task { await openCamera() }
            } label: {
                Label(isPairing ? "Pairing…" : "Open camera", systemImage: "qrcode.viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isPairing)
        case .accessDenied:
            hint("Camera access is off for Bismuth.")
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Text("Open Settings").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        case .accessRestricted:
            hint("Camera access is off for Bismuth. Paste the pairing link instead.")
        case .unsupported:
            hint("The camera can't scan here. Paste the pairing link instead.")
        }
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: "camera.metering.unknown")
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    /// Asks for access the first time (answered at once after that), and opens the camera on yes.
    private func openCamera() async {
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        access = Self.cameraAccess()
        if allowed {
            scannerFailed = false
            showCamera = true
        }
    }

    private static func cameraAccess() -> CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined: .notAsked
        case .authorized: .allowed
        case .restricted: .restricted
        case .denied: .denied
        @unknown default: .denied
        }
    }
}

/// The full-screen camera: takes the Mac's code as soon as it's read.
private struct PairingCameraView: View {
    let onCode: (String) -> Void
    let onFailure: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            QRScannerView(onCode: onCode, onFailure: onFailure)
                .ignoresSafeArea()
                .accessibilityLabel("Camera view for scanning the pairing code")
            VStack {
                Text("Point the camera at the code on your Mac")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding()
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                Spacer()
                Button(action: onCancel) {
                    Text("Cancel").frame(minWidth: 120, minHeight: 30)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding()
        }
        .accessibilityAction(.escape, onCancel)
    }
}

/// A live camera view that reports the first pairing code it reads, or that it can't scan.
private struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode, onFailure: onFailure) }

    func makeUIViewController(context: Context) -> ScannerHost {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced, recognizesMultipleItems: false,
                                                isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return ScannerHost(scanner: scanner, onFailure: onFailure)
    }

    func updateUIViewController(_ host: ScannerHost, context: Context) {}

    /// Holds the scanner as a child and starts it from `viewDidAppear`, the first moment scanning can start.
    final class ScannerHost: UIViewController {
        let scanner: DataScannerViewController
        private let onFailure: () -> Void

        init(scanner: DataScannerViewController, onFailure: @escaping () -> Void) {
            self.scanner = scanner
            self.onFailure = onFailure
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            addChild(scanner)
            scanner.view.frame = view.bounds
            scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(scanner.view)
            scanner.didMove(toParent: self)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            do { try scanner.startScanning() } catch { onFailure() }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            scanner.stopScanning()
        }
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onCode: (String) -> Void
        private let onFailure: () -> Void
        private var gate = ScanGate()

        init(onCode: @escaping (String) -> Void, onFailure: @escaping () -> Void) {
            self.onCode = onCode
            self.onFailure = onFailure
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let text = barcode.payloadStringValue, text.hasPrefix("bismuth-pair://"),
                   gate.accept() {
                    onCode(text)
                    return
                }
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            onFailure()
        }
    }
}
