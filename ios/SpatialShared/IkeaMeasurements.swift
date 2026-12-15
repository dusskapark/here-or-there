import Foundation

struct StudioError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension Furnishing {
    static let kinds = ["sofa","chair","table","desk","bed","shelf","cabinet","wardrobe","rug","appliance","other"]
    static let colors = ["#7095AB","#BF9068","#DECDB8","#E9E7DF","#5B6572","#7C9886","#B87258","#383E46"]
    var dimensions: String {
        [width,depth,height].map { $0.formatted(.number.precision(.fractionLength(0...1))) }.joined(separator: " × ") + " cm"
    }
    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 240 &&
        [width,depth,height].allSatisfy { (0.1...1500).contains($0) } &&
        color.range(of: #"^#[A-Fa-f0-9]{6}$"#, options: .regularExpression) != nil
    }
    var title: String {
        if article.isEmpty { return name }
        return String(name.split(separator: " ").first ?? "") + " " + label
    }
    var label: String {
        switch type {
        case "sofa": return "소파"
        case "chair": return "의자"
        case "table": return "테이블"
        case "desk": return "책상"
        case "bed": return "침대"
        case "shelf": return "선반"
        case "cabinet": return "수납장"
        case "wardrobe": return "옷장"
        case "rug": return "러그"
        case "appliance": return "가전"
        default: return "기타"
        }
    }
    var icon: String {
        switch type {
        case "sofa": return "sofa.fill"
        case "chair": return "chair.fill"
        case "table": return "table.furniture.fill"
        case "desk": return "desktopcomputer"
        case "bed": return "bed.double.fill"
        case "shelf": return "books.vertical.fill"
        case "cabinet": return "cabinet.fill"
        case "wardrobe": return "door.left.hand.closed"
        case "rug": return "rectangle.grid.3x2.fill"
        case "appliance": return "washer.fill"
        default: return "shippingbox.fill"
        }
    }
}

enum IkeaMeasurements {
    private struct Entry: Decodable {
        let name,type,url,article: String
        let width,depth,height: Float
        var value: Furnishing {
            let color = name.contains("white") ? "#E9E7DF" : name.contains("black") ? "#383E46" : "#727F91"
            return Furnishing(name:name,type:type,width:width,depth:depth,height:height,color:color,
                              source:"ikea",url:url,article:article)
        }
    }
    static let catalog: [Furnishing] = {
        guard let url = Bundle.main.url(forResource: "IkeaCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([Entry].self, from:data) else { return [] }
        return items.map(\.value)
    }()

    static func link(_ raw: String) throws -> URL {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0 != "?" && $0 != "#" }
        guard let url = try? IkeaProductPage.validatedURL(String(clean)) else {
            throw StudioError("IKEA 공식 상품의 전체 https 링크를 입력하세요.")
        }
        return url
    }

    static func lookup(_ raw: String) async throws -> Furnishing {
        let url = try link(raw)
        let digits = String(url.lastPathComponent.suffix(8))
        if var found = catalog.first(where: { $0.article.filter(\.isNumber) == digits }) {
            found.url = url.absoluteString
            return found
        }
        let html = try await IkeaProductPage.fetch(url.absoluteString)
        return try parse(html, url: url)
    }

    static func parse(_ html: String, url: URL) throws -> Furnishing {
        let fail = StudioError("상품 정보를 읽지 못했습니다. 외곽 치수를 직접 입력해 주세요.")
        func matches(_ pattern: String, in text: String) -> [[String]] {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive,.dotMatchesLineSeparators]) else {return []}
            let string = text as NSString
            return regex.matches(in:text,range:NSRange(location:0,length:string.length)).map { result in
                (1..<result.numberOfRanges).map { index in
                    let range = result.range(at:index)
                    return range.location == NSNotFound ? "" : string.substring(with:range)
                }
            }
        }
        let pattern = #"<script\b[^>]*\bid=["']pip-range-json-ld["'][^>]*>(.*?)</script>"#
        guard let payload = matches(pattern, in:html).first?.first,
              let product = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String:Any],
              product["@type"] as? String == "Product", let sku = product["sku"] as? String,
              sku.filter(\.isNumber) == String(url.lastPathComponent.suffix(8)),
              let name = product["name"] as? String, !name.isEmpty, name.count <= 240 else {throw fail}
        let classes = [("sofa","sofas?|couch|loveseat|소파"),("wardrobe","wardrobes?|옷장"),
            ("chair","(?:arm)?chairs?|stools?|의자"),("desk","desks?|책상"),("table","tables?|nightstands?|식탁|테이블"),
            ("bed","(?:day|bunk)?beds?|bedframe|침대"),("rug","rugs?|carpets?|러그"),
            ("cabinet","cabinets?|drawers|sideboards?|수납장|서랍장"),("shelf","shelf|shelving|shelves|bookcases?|선반|책장")]
        let kind = classes.first { name.range(of:"(?i)\\b(" + $0.1 + ")\\b", options:.regularExpression) != nil }?.0 ?? "other"
        func cm(_ raw: Any?) -> Float? {
            guard let text = raw as? String,
                  let m = matches(#"^\s*([0-9]+(?:[.,][0-9]+)?)\s*(mm|cm|m|in|")\s*$"#, in:text).first,
                  let value = Float(m[0].replacingOccurrences(of:",",with:".")) else {return nil}
            let factor:Float
            switch m[1].lowercased() { case "mm": factor = 0.1; case "m": factor = 100; case "cm": factor = 1; default: factor = 2.54 }
            return (value * factor * 100).rounded()/100
        }
        var rows = [String:Float]()
        let row = #"__measurement-name["']>([^<>]+)</span>\s*<span [^>]*__measurement-value["']>([^<>]+)</span>"#
        for pair in matches(row,in:html) {
            rows[pair[0].lowercased().trimmingCharacters(in:.whitespacesAndNewlines)] = cm(pair[1])
        }
        let w = cm(product["width"]) ?? rows["width"] ?? rows["diameter"] ?? 0
        let d = cm(product["depth"]) ?? rows["depth"] ?? rows["length"] ?? rows["diameter"] ?? 0
        let h = cm(product["height"]) ?? rows["height"] ?? rows["max. height"] ?? (kind == "rug" ? rows["thickness"] : nil) ?? 0
        return Entry(name:name,type:kind,url:url.absoluteString,article:sku,width:w,depth:d,height:h).value
    }
}
