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

    private var canScan: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable && !scannerFailed }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Pair with your Mac").font(.largeTitle.bold())
                Text("Open Bismuth on your Mac, show the pairing code, and point the camera at it.")
                    .foregroundStyle(.secondary)
                if canScan {
                    QRScannerView { link in Task { await pair(link) } }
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
        await model?.pair(link: link)
    }
}

/// A live camera view that reports the first QR code it reads.
struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced, recognizesMultipleItems: false,
                                                isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    /// Scanning can only start once the view is on screen, so each update tries again until it is running.
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning, scanner.view.window != nil { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var reported = false

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !reported else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let text = barcode.payloadStringValue, text.hasPrefix("bismuth-pair://") {
                    reported = true
                    onCode(text)
                    return
                }
            }
        }
    }
}
