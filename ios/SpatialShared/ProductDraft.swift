import Foundation

/// One offline importer for the Mac form and the iOS planner. Never fetch the supplied URL.
struct ProductDraft {
    var name: String
    var type: String
    var width, depth, height: Float?
    var url = ""
    var colorIndex: Int?

    // Preview even a link with no dimensions, without silently saving a preset size.
    var preview: Self {
        var sample = self
        let basic = Self.examples.first { $0.type == type }
        sample.width = width ?? basic?.width ?? 60
        sample.depth = depth ?? basic?.depth ?? 60
        sample.height = height ?? basic?.height ?? 60
        return sample
    }

    static let examples: [Self] = [
        .init(name:L10n.text("2인용 소파"),type:"sofa",width:165,depth:85,height:80),
        .init(name:L10n.text("원목 식탁"),type:"table",width:140,depth:80,height:75),
        .init(name:L10n.text("식탁 의자"),type:"chair",width:45,depth:50,height:85),
        .init(name:L10n.text("낮은 선반"),type:"shelf",width:75,depth:35,height:80),
        .init(name:L10n.text("양문 옷장"),type:"wardrobe",width:120,depth:60,height:210),
        .init(name:L10n.text("싱글 침대"),type:"bed",width:105,depth:205,height:90),
        .init(name:L10n.text("서랍 책상"),type:"desk",width:120,depth:60,height:74),
        .init(name:L10n.text("거실 수납장"),type:"cabinet",width:150,depth:40,height:55),
        .init(name:L10n.text("러그"),type:"rug",width:160,depth:230,height:1)
    ]

    enum InputError: LocalizedError {
        case address, details
        var errorDescription: String? {
            switch self {
            case .address: return L10n.text("https://로 시작하는 상품 주소 하나를 입력해 주세요.")
            case .details: return L10n.text("상품 주소나 가구 규격을 입력해 주세요. 규격은 4,000자까지 읽을 수 있어요.")
            }
        }
    }

    static func link(_ raw: String) throws -> URL {
        let input = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard input.utf8.count <= 2048, !input.contains(where: { $0.isWhitespace || $0 == "\\" }),
              var parts = URLComponents(string:input), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil,
              let host = parts.url?.host(), host.contains("."), !host.hasSuffix("."),
              host.last?.isLetter == true, !host.hasSuffix(".local") else { throw InputError.address }
        parts.fragment = nil
        // Keep product selectors when a store uses query strings. Drop trackers and session tokens.
        let keys = ["id","sku","variant","product","product_id","productid","item","itemid","goodsno","goods_no","product_no"]
        let items = parts.queryItems?.filter { keys.contains($0.name.lowercased()) && $0.value?.isEmpty == false } ?? []
        parts.queryItems = items.isEmpty ? nil : items
        guard let url = parts.url, url.absoluteString.utf8.count <= 2048, (!url.path.isEmpty && url.path != "/" || !items.isEmpty) else { throw InputError.address }
        return url
    }

    static func read(link raw: String, details: String) throws -> Self {
        let input = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let text = details.trimmingCharacters(in:.whitespacesAndNewlines)
        guard details.utf8.count <= 16000, details.count <= 4000, !input.isEmpty || !text.isEmpty else { throw InputError.details }
        let address = input.isEmpty ? nil : try link(input)
        let slug = (address?.lastPathComponent ?? "")
            .replacingOccurrences(of:#"(?i)\.html?$|(?:^|[-_])s?\d{6,}$"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"[-_]+"#,with:" ",options:.regularExpression)
        let first = text.components(separatedBy:.newlines).first ?? ""
        let title = first.count <= 100 && !first.contains(where: \.isNumber) &&
            first.range(of:#"(?i)width|height|depth|length|dimensions|size|규격|치수|가로|깊이|높이|너비|크기|https?://"#,options:.regularExpression) == nil
        let name = title && !first.isEmpty ? first : slug
        let kinds = [("sofa",#"\b(sofas?|couch|loveseat)\b|소파|쇼파"#),
                     ("wardrobe",#"\bwardrobes?\b|옷장"#), ("chair",#"\b((arm)?chairs?|stools?)\b|의자|스툴"#),
                     ("desk",#"\bdesks?\b|책상"#), ("table",#"\b(tables?|nightstands?)\b|테이블|식탁"#),
                     ("bed",#"\b((day|bunk)?beds?|bedframe)\b|침대"#), ("rug",#"\b(rugs?|carpets?)\b|러그"#),
                     ("cabinet",#"\b(cabinets?|drawers|sideboards?|cupboards?)\b|서랍장|수납장"#),
                     ("shelf",#"\b(shelf|shelving|shelves|bookcases?)\b|선반|책장"#)]
        let kind = kinds.first { (name+" "+slug).range(of:$0.1,options:[.regularExpression,.caseInsensitive]) != nil }?.0 ?? "other"
        let colors = [#"\b(blue|navy)\b|파랑|블루|남색"#, #"\b(brown|oak|walnut|wood)\b|갈색|오크|원목"#,
                      #"\b(beige|cream|sand)\b|베이지|크림"#, #"\b(white|ivory)\b|흰색|화이트|아이보리"#,
                      #"\b(gr[ae]y|silver)\b|회색|그레이"#, #"\b(green|olive)\b|녹색|그린|올리브"#,
                      #"\b(red|coral|orange)\b|빨강|레드|주황"#, #"\b(black|charcoal)\b|검정|블랙|차콜"#]
        let color = colors.firstIndex { (name+" "+slug).range(of:$0,options:[.regularExpression,.caseInsensitive]) != nil }
        let values = dimensions(in:text.isEmpty ? slug : text)
        return Self(name:String(name.prefix(240)),type:kind,width:values["w"],depth:values["d"],height:values["h"],
                    url:address?.absoluteString ?? "",colorIndex:color)
    }

    // Accept explicit units only. Do not complete missing measurements from example furniture.
    private static func dimensions(in raw: String) -> [String:Float] {
        let label = #"width|depth|height|length|가로|너비|폭|깊이|세로|길이|높이|[wdhl]"#
        let number = #"\d{1,5}(?:[.,]\d{1,3})?"#
        let unit = #"(?:mm|cm|m|inches|inch|in|["″])"#
        let separator = #"\s*[x×*]\s*"#
        func matches(_ pattern: String, _ line: String) -> [[String]] {
            guard let re = try? NSRegularExpression(pattern:pattern) else { return [] }
            return re.matches(in:line,range:NSRange(line.startIndex...,in:line)).map { m in
                (1..<m.numberOfRanges).map { i in Range(m.range(at:i),in:line).map {String(line[$0])} ?? "" }
            }
        }
        func axis(_ label:String) -> String {
            switch label {
            case "w","width","가로","너비","폭": return "w"
            case "d","depth","깊이","세로": return "d"
            case "h","height","높이": return "h"
            default: return "l"
            }
        }
        var parts = [(String,String,String)]()
        for rawLine in raw.lowercased().components(separatedBy:.newlines) {
            let line = rawLine.split(whereSeparator: \.isWhitespace).joined(separator:" ")
            if !line.contains(where: \.isNumber) {continue}
            if line.range(of:#"packag|packing|carton|seat |armrest|backrest|mattress|포장|박스|좌석|시트|좌판|등받이|팔걸이|매트리스"#,options:.regularExpression) != nil { continue }
            let value = "("+number+")\\s*("+unit+")?"
            let token = "(?:("+label+")\\s*[:：]?\\s*)?"+value+"\\s*("+label+")?"
            let series = matches("(?<![\\d.,-])"+token+separator+token+separator+token+"\\s*\\(?("+unit+")?\\)?(?![\\d.])",line)
            if !series.isEmpty {
                guard series.count == 1 else { return [:] }
                let labels = matches("("+label+")"+separator+"("+label+")"+separator+"("+label+")",line).first
                let row = series[0]
                for i in 0..<3 {
                    let offset = i * 4
                    let key = labels?[i] ?? [row[offset],row[offset+3]].first(where:{!$0.isEmpty}) ?? ["w","d","h"][i]
                    parts.append((axis(key),row[offset+1],row[offset+2].isEmpty ? row[12] : row[offset+2]))
                }
            } else {
                let pairs = matches("(?:^|[\\s,;/])("+label+")\\s*[:：]?\\s*"+value+"(?=$|[\\s,;/])",line)
                for pair in pairs { parts.append((axis(pair[0]),pair[1],pair[2])) }
            }
        }
        let units = Set(parts.map(\.2).filter{!$0.isEmpty})
        let keys = Set(parts.map(\.0))
        guard keys.count == parts.count, parts.count <= 3 else { return [:] }
        var result = [String:Float]()
        for (key,num,suffix) in parts {
            let u = suffix.isEmpty && units.count == 1 ? units.first ?? "" : suffix
            guard !u.isEmpty, let n = Float(num.replacingOccurrences(of:",",with:".")) else { continue }
            let factor: Float = u == "mm" ? 0.1 : u == "cm" ? 1 : u == "m" ? 100 : 2.54
            let cm = (n * factor * 100).rounded()/100
            if (0.1...1500).contains(cm) { result[key] = cm }
        }
        // L × W × H denotes length along the front, width from front to back.
        if keys.contains("l"), !keys.contains("d") {
            if parts.first?.0 == "l" {
                result["d"] = result["w"]
                result["w"] = result["l"]
            } else { result["d"] = result["l"] }
        } else if !keys.contains("w") { result["w"] = result["l"] }
        return result
    }
}
