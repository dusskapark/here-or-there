import CoreImage
import CoreVideo
import ImageIO
import simd
import XCTest
@testable import SpatialCapture

final class ZoomTests: XCTestCase {
    func testOpticalModesKeepEveryPixel() {
        for zoom: CGFloat in [0.5, 1] {
            let crop = SensorCrop(width: 1920, height: 1440, zoom: zoom)
            XCTAssertEqual([crop.x, crop.y, crop.width, crop.height], [0, 0, 1920, 1440])
        }
    }

    func testCropShiftsPrincipalPointWithoutResampling() {
        let crop = SensorCrop(width: 1920, height: 1440, zoom: 2)
        XCTAssertEqual([crop.x, crop.y, crop.width, crop.height], [480, 360, 960, 720])
        let source = simd_float3x3(columns: (SIMD3(1200, 0, 0), SIMD3(0, 1210, 0), SIMD3(953, 727, 1)))
        let size = CGSize(width: 1920, height: 1440)
        XCTAssertEqual(crop.intrinsics(source, from: size, to: size),
                       [1200, 0, 0, 0, 1210, 0, 473, 367, 1])
        let high = SensorCrop(width: 3840, height: 2880, zoom: 2)
        XCTAssertEqual(high.intrinsics(source, from: size, to: CGSize(width: 3840, height: 2880)),
                       [2400, 0, 0, 0, 2420, 0, 946, 734, 1])
    }

    func testColorAndThumbnailUseSameCenterCrop() throws {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 160, y: 120, width: 320, height: 240))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480)))
        let image = SensorCrop(width: 640, height: 480, zoom: 2).image(source)
        XCTAssertEqual(image.extent, CGRect(x: 0, y: 0, width: 320, height: 240))
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let output = try XCTUnwrap(FrameEncoder.jpegs(image, context: context))
        for (data, width, height, orientation) in [(output.full, 320, 240, 6), (output.thumbnail, 240, 320, 1)] {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, width)
            XCTAssertEqual(props[kCGImagePropertyPixelHeight] as? Int, height)
            XCTAssertEqual(props[kCGImagePropertyOrientation] as? Int ?? 1, orientation)
            let decoded = try XCTUnwrap(CIImage(data: data))
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            context.render(decoded, toBitmap: &pixels, rowBytes: width * 4, bounds: decoded.extent,
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            XCTAssertGreaterThan(try XCTUnwrap(pixels.min()), 245)
        }
    }

    func testDepthAndConfidenceCropRemovePaddingAndSelectCorrespondingSamples() throws {
        let crop = SensorCrop(width: 8, height: 8, zoom: 2)
        let expected: [UInt8] = [18, 19, 20, 21, 26, 27, 28, 29, 34, 35, 36, 37, 42, 43, 44, 45]
        for (format, bytes) in [(kCVPixelFormatType_DepthFloat32, 4), (kCVPixelFormatType_OneComponent8, 1)] {
            var result: CVPixelBuffer?
            let properties = [kCVPixelBufferBytesPerRowAlignmentKey: 64] as CFDictionary
            XCTAssertEqual(CVPixelBufferCreate(nil, 8, 8, format, properties, &result), kCVReturnSuccess)
            let buffer = try XCTUnwrap(result)
            do {
                XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, []), kCVReturnSuccess)
                defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
                let pitch = CVPixelBufferGetBytesPerRow(buffer)
                for y in 0..<8 {
                    for x in 0..<8 {
                        let p = base.advanced(by: y * pitch + x * bytes)
                        if bytes == 1 { p.storeBytes(of: UInt8(y * 8 + x), as: UInt8.self) }
                        else { p.storeBytes(of: Float(y * 8 + x), as: Float.self) }
                    }
                }
            }
            let output = try XCTUnwrap(FrameEncoder.packed(buffer, bytesPerSample: bytes, crop: crop))
            if bytes == 1 { XCTAssertEqual(output, Data(expected)) }
            else { XCTAssertEqual(output, expected.map(Float.init).withUnsafeBytes { Data($0) }) }
        }
    }

    func testUltrawideDedupIgnoresExposureChangesAndAcceptsNewScene() {
        let first = UltraWideSignature(luma: [40, 70, 120, 100])
        XCTAssertTrue(first.changed(since: nil))
        XCTAssertFalse(first.changed(since: first))
        XCTAssertFalse(UltraWideSignature(luma: [65, 96, 145, 125]).changed(since: first))
        XCTAssertTrue(UltraWideSignature(luma: [121, 90, 40, 60]).changed(since: first))
    }
}
