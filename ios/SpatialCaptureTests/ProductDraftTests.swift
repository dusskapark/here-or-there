import XCTest
@testable import SpatialCapture

final class ProductDraftTests: XCTestCase {
    func testProductReferenceDoesNotRequireAMerchantCatalog() throws {
        for address in ["https://store.example/products/example-sofa-12345678/",
                        "https://furniture.example/products/sample-sofa",
                        "https://shop.example/소파", "https://retail.example/products/sample-sofa"] {
            let item = try ProductDraft.read(link:address+"?utm_campaign=abc#reviews",details:"")
            XCTAssertEqual(item.type,"sofa")
            XCTAssertNil(item.width)
            XCTAssertNil(item.depth)
            XCTAssertNil(item.height)
            XCTAssertFalse(item.url.contains("utm"))
            XCTAssertFalse(item.url.contains("reviews"))
        }
        XCTAssertEqual(try ProductDraft.link("https://store.example/p?id=7&token=secret").absoluteString,"https://store.example/p?id=7")
        for bad in ["", "https://user:pass@shop.example/sofa", "https://127.0.0.1/test","https://localhost/test",
                    "javascript:void(0)","file:///path","http://shop.example/product","https://store.example/"] {
            XCTAssertThrowsError(try ProductDraft.link(bad),bad)
        }
        XCTAssertThrowsError(try ProductDraft.read(link:"",details:String(repeating:"a",count:4001)))
    }

    func testExplicitDimensionsAndOrder() throws {
        for spec in ["180 × 90 × 75 cm","W1800 D900 H750 mm","Dimensions: L 180 x W 90 x H 75 cm",
                     "H x W x D: 75 x 180 x 90 cm", "180W x 90D x 75H cm","W180 x D90 x H75 (cm)",
                     "Width: 180 cm\nSeat depth 45 cm\nDepth: 900 mm\nHeight: 75 cm\nPackage: 220 x 145 x 100 cm",
                     "가로 180cm 깊이 90cm 높이 75cm","1,8 m × 900 mm × 75 cm","W180 cm, D90 cm, H75 cm"] {
            let item = try ProductDraft.read(link:"",details:"원목 식탁\n"+spec)
            XCTAssertEqual(item.name,"원목 식탁")
            XCTAssertEqual(item.type,"table")
            XCTAssertEqual([item.width,item.depth,item.height],[180,90,75],spec)
        }
        let chair = try ProductDraft.read(link:"https://shop.example/linen-chair-42x55x85cm",details:"")
        XCTAssertEqual([chair.width,chair.depth,chair.height],[42,55,85])
        XCTAssertEqual(try ProductDraft.read(link:"",details:"width: 10 in").width,25.4)
    }

    func testMissingConflictingAndPackageSizesStayUnresolved() throws {
        for text in ["Packaging 190 × 95 × 85 cm", "Seat height 42 cm\nArmrest width 10 cm", "180x70x75",
                     "180x70x75 cm\n80x50x42 cm","침대\n포장 120 x 210 x 70cm", "1 x 2 m", "width 9999 cm"] {
            let item = try ProductDraft.read(link:"",details:text)
            XCTAssertEqual([item.width,item.depth,item.height],[nil,nil,nil],text)
        }
        let item = try ProductDraft.read(link:"https://shop.example/sofa",details:"W180cm, D90cm")
        XCTAssertEqual([item.width,item.depth,item.height],[180,90,nil])
    }

    func testColorPreviewNeverSuppliesMissingSizes() throws {
        let item = try ProductDraft.read(link:"https://shop.example/products/blue-linen-sofa",details:"")
        XCTAssertEqual(item.colorIndex,0)
        XCTAssertEqual(item.type,"sofa")
        XCTAssertNil(item.width)
        XCTAssertNotNil(item.preview.width)
        XCTAssertEqual(try ProductDraft.read(link:"",details:"Width 90cm Length 200cm Height 75cm").depth,200)
    }

    func testExamplesAreLocalAndUnbranded() {
        XCTAssertFalse(ProductDraft.examples.isEmpty)
        XCTAssertTrue(ProductDraft.examples.allSatisfy { $0.url.isEmpty && $0.width != nil && $0.depth != nil && $0.height != nil })
    }
}
