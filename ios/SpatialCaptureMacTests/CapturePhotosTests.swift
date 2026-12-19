import XCTest
import ImageIO
import UniformTypeIdentifiers
import ZIPFoundation
@testable import SpatialCaptureMac

final class CapturePhotosTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var cache: URL { root.appendingPathComponent("home", isDirectory: true) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func photo(_ file: String, ordinal: Int = 1) -> PhotoMatch {
        PhotoMatch(file: file, rect: [0.1,0.2,0.4,0.3], ordinal: ordinal)
    }

    private func jpeg() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 1800, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.5, green: 0.25, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1800, height: 900))
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let metadata: [CFString:Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "private-test-author"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 1.5, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "private-test-comment"],
        ]
        CGImageDestinationAddImage(dest, try XCTUnwrap(context.makeImage()), metadata as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    private func properties(_ bytes: Data) throws -> [CFString:Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(bytes as CFData, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any])
    }

    private func archive(_ images: [String:Data]) throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString + ".zip")
        let zip = try Archive(url: url, accessMode: .create)
        for (path, bytes) in images {
            try zip.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count), compressionMethod: .deflate) {
                offset, length in bytes.subdata(in: Int(offset)..<(Int(offset)+length))
            }
        }
        return url
    }

    @MainActor func testSpatialHomeTransfersPhotosModelAndEditableLayoutsToFreshLibrary() async throws {
        let camera = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1]
        var chair = camera
        chair[14] = -4
        let shots: [[String:Any]] = (1...2).map { i in
            ["photo":"photos/view-\(i).jpg","tracking":"normal","segment":"A","orientation":6,
             "width":1800,"height":900,"transform":camera,"intrinsics":[900,0,0, 0,900,0, 900,450,1]]
        }
        let manifest: [String:Any] = ["schemaVersion":1,"roomPlans":[["file":"rooms/a.json","segment":"A"]],"shots":shots]
        let room: [String:Any] = ["objects":[["category":"chair","dimensions":[1,1,1],"transform":chair]]]
        let photo = try jpeg()
        let raw = try archive(["manifest.json":try JSONSerialization.data(withJSONObject:manifest),
                               "rooms/a.json":try JSONSerialization.data(withJSONObject:room),
                               "photos/view-1.jpg":photo,"photos/view-2.jpg":photo])
        let scan = try Data(contentsOf:raw)
        let model = try CaptureEngine.sample()
        let glb = root.appendingPathComponent("Studio.glb")
        try model.write(to:glb)
        let source = Studio(disk:StudioDisk(root:cache))
        await source.open(glb)
        await source.open(raw,inventoryOnly:true)
        XCTAssertNil(source.error)
        XCTAssertNil(source.photoIssue)
        let id = try XCTUnwrap(source.space?.candidates.first?.id)
        let album = source.album(id)
        XCTAssertEqual(album.matches.count,2)
        let cover = try XCTUnwrap(album.matches.last)
        source.setCover(cover,in:album)
        source.returnToCanvas()
        XCTAssertTrue(source.createDesign(from:.empty,name:"Reading corner"))
        source.add(Furnishing(name:"Desk",type:"desk",width:100,depth:60,height:72),point:[1,1])
        let space = try XCTUnwrap(source.space)
        XCTAssertEqual(space.design.items.count,1)
        let document = root.appendingPathComponent(source.exportFilename(source.defaultProject))
        XCTAssertEqual(document.pathExtension,"spatialhome")
        await source.save(source.defaultProject,to:document)
        XCTAssertNil(source.error)
        for url in [cache,glb,raw] {try FileManager.default.removeItem(at:url)}

        let destination = Studio(disk:StudioDisk(root:root.appendingPathComponent("Other Mac")))
        await destination.open(document)
        XCTAssertNil(destination.error)
        let imported = try XCTUnwrap(destination.space)
        XCTAssertNotEqual(imported.id,space.id)
        XCTAssertEqual(imported.designs,space.designs)
        XCTAssertEqual(imported.active,space.active)
        XCTAssertEqual(imported.candidates,space.candidates)
        XCTAssertEqual(try Data(contentsOf:destination.disk.model(imported.id)),model)
        XCTAssertEqual(try Data(contentsOf:CapturePhotos.original(destination.photoDirectory)),scan)
        XCTAssertEqual(destination.cover(in:destination.album(id)),cover)
        XCTAssertEqual(destination.reviewPhotos,source.reviewPhotos)
        XCTAssertTrue(destination.editing)
        destination.add(Furnishing(name:"Lamp",type:"lamp",width:25,depth:25,height:120),point:[-1,1])
        XCTAssertEqual(destination.items.count,2)
        await destination.save(.archive,to:document)
        XCTAssertNil(destination.error)
        guard case .project(let edited,let original?) = try StudioInput.read(document) else {
            return XCTFail("Missing project or capture")
        }
        XCTAssertEqual(edited.space.design.items.count,2)
        XCTAssertEqual(try Data(contentsOf:original.url),scan)
        XCTAssertEqual(edited.model,model)

        // Losing the original must not replace the last complete backup with a preview-only copy.
        let intact = try Data(contentsOf:document)
        try FileManager.default.removeItem(at:CapturePhotos.original(destination.photoDirectory))
        destination.refreshPhotos()
        XCTAssertTrue(destination.needsOriginalForProject)
        await destination.save(.archive,to:document)
        XCTAssertNotNil(destination.error)
        XCTAssertEqual(try Data(contentsOf:document),intact)
    }

    func testSharedPhotoDownsamplesRotatesAndDropsMetadata() throws {
        let a = UUID(), b = UUID(), first = photo("photos/Shot_A-1.jpg")
        var other = first
        other.rect = nil
        let original = try jpeg()
        let input = try properties(original)
        XCTAssertEqual(input[kCGImagePropertyOrientation] as? Int, 6)
        XCTAssertNotNil(input[kCGImagePropertyGPSDictionary])
        XCTAssertNotNil(input[kCGImagePropertyExifDictionary])
        let zip = try archive([first.file: original, "photos/unselected.jpg": original])
        let expected = [a:[first], b:[other]]
        let stored = try CapturePhotos.store(zip, matches: [a:[first,first], b:[other]], directory: cache)
        XCTAssertEqual(stored, expected)
        XCTAssertEqual(CapturePhotos.read(cache), expected)
        let file = CapturePhotos.imageURL(first, directory: cache)
        let contents = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        XCTAssertEqual(contents.filter { $0.hasSuffix(".jpg") }, [file.lastPathComponent])
        let perms = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)
        let output = try Data(contentsOf: file)
        let info = try properties(output)
        XCTAssertEqual(info[kCGImagePropertyPixelWidth] as? Int, 700)
        XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 1400)
        XCTAssertEqual(info[kCGImagePropertyOrientation] as? Int ?? 1, 1)
        XCTAssertNil(info[kCGImagePropertyGPSDictionary])
        XCTAssertNil(info[kCGImagePropertyExifDictionary])
        XCTAssertNil(output.range(of: Data("private-test-".utf8)))
    }

    func testFailurePreservesCurrentGenerationAndPartialSuccessReplacesIt() throws {
        let id = UUID(), first = photo("photos/one.jpg"), next = photo("photos/two.jpg", ordinal: 2)
        let broken = photo("photos/broken.jpg"), missing = photo("photos/missing.jpg")
        let invalid = photo("photos/../outside.jpg")
        let bytes = try jpeg()
        let zip = try archive([first.file: bytes, next.file: bytes, broken.file: Data([1,2,3])])
        let old = try CapturePhotos.store(zip, matches: [id:[first]], directory: cache)
        let previous = CapturePhotos.imageURL(first, directory: cache)
        let original = try Data(contentsOf: previous)
        XCTAssertThrowsError(try CapturePhotos.store(zip, matches: [id:[broken, missing]], directory: cache))
        XCTAssertThrowsError(try CapturePhotos.store(zip, matches: [:], directory: cache))
        XCTAssertEqual(CapturePhotos.read(cache), old)
        XCTAssertEqual(try Data(contentsOf: previous), original)
        let result = try CapturePhotos.store(zip, matches: [id:[broken, invalid, next, missing]], directory: cache)
        XCTAssertEqual(result, [id:[next]])
        XCTAssertFalse(FileManager.default.fileExists(atPath: previous.path))
        XCTAssertEqual(CapturePhotos.read(cache), result)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path).count, 1)
        try FileManager.default.removeItem(at: CapturePhotos.imageURL(next, directory: cache))
        XCTAssertTrue(CapturePhotos.read(cache).isEmpty)
    }

    func testRejectsUntrustedMatchesAndSymbolicLinks() throws {
        let id = UUID(), valid = photo("photos/valid.jpg")
        var badRect = valid
        badRect.rect = [0.9,0,0.2,1]
        let zip = try archive([valid.file: jpeg()])
        let bad = [badRect, photo("photos/.jpg"), photo("photos/private/one.jpg"),
                   photo("photos/valid.jpg", ordinal: 0), photo("other.jpg")]
        XCTAssertThrowsError(try CapturePhotos.store(zip, matches: [id:bad], directory: cache))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        let link = root.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertThrowsError(try CapturePhotos.store(zip, matches: [id:[valid]], directory: link))
        XCTAssertTrue(CapturePhotos.read(link).isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 2)
    }
}
