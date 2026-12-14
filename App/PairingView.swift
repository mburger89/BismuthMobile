import AVFoundation
import BismuthMobileKit
import SwiftUI
import VisionKit

/// Not paired: scan the code on the Mac, or paste its link.
struct PairingView: View {
    @Environment(AppState.self) private var app
    @State private var model: PairingModel?
    @State private var pasted = ""
    @State private var scannerFailed = false
    @State private var scanGeneration = 0

    private var canScan: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable && !scannerFailed }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Pair with your Mac").font(.largeTitle.bold())
                Text("Open Bismuth on your Mac, show the pairing code, and point the camera at it.")
                    .foregroundStyle(.secondary)
                if canScan {
                    QRScannerView(generation: scanGeneration) { link in Task { await pair(link) } }
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 20))
                        .accessibilityLabel("Camera view for scanning the pairing code")
                } else {
                    Label("The camera can't scan here. Paste the pairing link instead.", systemImage: "camera.metering.unknown")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Paste pairing link").font(.headline)
                    TextField("bismuth-pair://…", text: $pasted, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await pair(pasted) }
                    } label: {
                        Text(model?.isPairing == true ? "Pairing…" : "Pair").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model?.isPairing == true)
                }
                if let error = model?.error {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
            }
            .padding()
        }
        .onAppear {
            model = PairingModel(connection: app.connection, deviceName: app.deviceName, topic: AppState.bundleID)
        }
    }

    private func pair(_ link: String) async {
        if await model?.pair(link: link) == false { scanGeneration += 1 }
    }
}

/// A live camera view that reports a QR code it reads. After a code is taken it reports no more until `generation`
/// changes (the caller bumps it when pairing failed, so the next scan works).
struct QRScannerView: UIViewControllerRepresentable {
    let generation: Int
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> ScannerHost {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced, recognizesMultipleItems: false,
                                                isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return ScannerHost(scanner: scanner)
    }

    func updateUIViewController(_ host: ScannerHost, context: Context) {
        context.coordinator.onCode = onCode
        if context.coordinator.generation != generation {
            context.coordinator.generation = generation
            context.coordinator.reset()
        }
    }

    /// Holds the scanner as a child and starts it from `viewDidAppear`, the first moment scanning can start.
    final class ScannerHost: UIViewController {
        let scanner: DataScannerViewController

        init(scanner: DataScannerViewController) {
            self.scanner = scanner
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
            try? scanner.startScanning()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            scanner.stopScanning()
        }
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        var generation = 0
        private var gate = ScanGate()

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func reset() { gate.reset() }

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
    }
}
