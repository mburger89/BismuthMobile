/// Camera permission, as the pairing screen needs it.
public enum CameraAccess: Sendable {
    case notAsked, allowed, denied, restricted
}

/// What the pairing screen offers for scanning the Mac's code.
public enum ScanOffer: Equatable, Sendable {
    /// The "Open camera" button. Access is asked for on the first tap.
    case camera
    /// The button again, after the scanner failed to start.
    case cameraFailed
    /// The person turned camera access off; Settings can turn it on.
    case accessDenied
    /// The device forbids camera access; nothing the person can change from here.
    case accessRestricted
    /// This device can't scan at all: only the pasted link.
    case unsupported

    public init(supported: Bool, access: CameraAccess, failed: Bool) {
        if !supported { self = .unsupported; return }
        switch access {
        case .denied: self = .accessDenied
        case .restricted: self = .accessRestricted
        case .notAsked, .allowed: self = failed ? .cameraFailed : .camera
        }
    }

    public var offersCamera: Bool { self == .camera || self == .cameraFailed }
}
