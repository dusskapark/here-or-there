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
        validBoxes && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 240 &&
        [width,depth,height].allSatisfy { (0.1...1500).contains($0) } &&
        color.range(of: #"^#[A-Fa-f0-9]{6}$"#, options: .regularExpression) != nil
    }
    var aiSource: String? {
        guard source == "ai" else {return nil}
        let store = group.isEmpty ? URL(string:url)?.host() : group
        return [store, needsCheck ? L10n.text("치수 추정") : nil].compactMap{$0}.joined(separator:" · ")
    }
    var title: String {
        if article.isEmpty { return name }
        return String(name.split(separator: " ").first ?? "") + " " + label
    }
    var label: String {
        switch type {
        case "sofa": return L10n.text("소파")
        case "chair": return L10n.text("의자")
        case "table": return L10n.text("테이블")
        case "desk": return L10n.text("책상")
        case "bed": return L10n.text("침대")
        case "shelf": return L10n.text("선반")
        case "cabinet": return L10n.text("수납장")
        case "wardrobe": return L10n.text("옷장")
        case "rug": return L10n.text("러그")
        case "appliance": return L10n.text("가전")
        default: return L10n.text("기타")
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

extension ProductDraft {
    static let catalog = examples.map(\.item)

    var item: Furnishing {
        Furnishing(name:name,type:type,width:width ?? 0,depth:depth ?? 0,height:height ?? 0,
                   color:colorIndex.map { Furnishing.colors[$0] } ?? "#84A0AC",source:url.isEmpty ? "manual" : "product",url:url)
    }
}
