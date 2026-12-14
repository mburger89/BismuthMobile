import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import BismuthMobileKit

@Suite struct PhotoPreparerTests {
    func image(width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try #require(context.makeImage())
        let out = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cg, nil)
        #expect(CGImageDestinationFinalize(destination))
        return out as Data
    }

    func size(of data: Data) throws -> (Int, Int, String) {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return (props[kCGImagePropertyPixelWidth] as! Int, props[kCGImagePropertyPixelHeight] as! Int,
                CGImageSourceGetType(source) as String? ?? "")
    }

    @Test func photoDownsizedTo2048() throws {
        let jpeg = try PhotoPreparer.jpeg(from: try image(width: 4000, height: 1000))
        let (width, height, type) = try size(of: jpeg)
        #expect(width == 2048)
        #expect(height == 512)
        #expect(type == UTType.jpeg.identifier)
    }

    @Test func smallPhotoIsNotEnlarged() throws {
        let (width, height, _) = try size(of: try PhotoPreparer.jpeg(from: try image(width: 300, height: 200)))
        #expect(width == 300)
        #expect(height == 200)
    }

    @Test func garbageThrows() {
        #expect(throws: PhotoPreparer.Unreadable.self) { try PhotoPreparer.jpeg(from: Data("not an image".utf8)) }
    }
}
