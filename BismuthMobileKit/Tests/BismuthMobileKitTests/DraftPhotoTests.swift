import BismuthMobileKit
import Foundation
import Testing

struct DraftPhotoTests {
    private let shot = Data([1, 2, 3])

    /// The box names a photo by itself, not by its place, which moves or goes when the box is emptied.
    @Test func eachPhotoIsItsOwnEvenWithTheSameBytes() {
        let photos = [DraftPhoto(shot), DraftPhoto(shot)]
        #expect(photos[0].id != photos[1].id)
        #expect(photos.data == [shot, shot])
    }

    @Test func removingTakesThatPhotoAndKeepsTheOthers() {
        let first = DraftPhoto(Data([1])), second = DraftPhoto(Data([2])), third = DraftPhoto(Data([3]))
        var photos = [first, second, third]
        photos.remove(second.id)
        #expect(photos == [first, third])
    }

    /// A remove button can be tapped once more while its photo goes.
    @Test func removingAPhotoThatIsGoneDoesNothing() {
        let photo = DraftPhoto(shot)
        var photos = [photo]
        photos.remove(photo.id)
        photos.remove(photo.id)
        #expect(photos.isEmpty)
    }
}
