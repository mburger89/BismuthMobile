import Testing
@testable import BismuthMobileKit

@Suite struct ScanOfferTests {
    @Test(arguments: [CameraAccess.notAsked, .allowed])
    func cameraIsOfferedUnlessAccessIsOff(access: CameraAccess) {
        #expect(ScanOffer(supported: true, access: access, failed: false) == .camera)
    }

    @Test func deniedAndRestrictedDiffer() {
        #expect(ScanOffer(supported: true, access: .denied, failed: false) == .accessDenied)
        #expect(ScanOffer(supported: true, access: .restricted, failed: false) == .accessRestricted)
    }

    @Test(arguments: [CameraAccess.notAsked, .allowed, .denied, .restricted], [false, true])
    func unsupportedDeviceOnlyPastes(access: CameraAccess, failed: Bool) {
        #expect(ScanOffer(supported: false, access: access, failed: failed) == .unsupported)
    }

    @Test func aFailedScannerSaysSoAndCanBeOpenedAgain() {
        let offer = ScanOffer(supported: true, access: .allowed, failed: true)
        #expect(offer == .cameraFailed && offer.offersCamera)
    }

    @Test func accessOffOutranksAFailure() {
        #expect(ScanOffer(supported: true, access: .denied, failed: true) == .accessDenied)
    }

    @Test func onlyTheCameraStatesOfferTheButton() {
        #expect(ScanOffer.camera.offersCamera)
        #expect(!ScanOffer.accessDenied.offersCamera)
        #expect(!ScanOffer.accessRestricted.offersCamera)
        #expect(!ScanOffer.unsupported.offersCamera)
    }
}
