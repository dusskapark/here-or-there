import Foundation

/// Product research and image understanding happen in the user's AI client.
/// Only a bounded, declarative shape and its provenance cross the local bridge.
struct FurnitureRequest: Codable {
    let name, kind, color, evidence: String
    let width_cm, depth_cm, height_cm: Float
    let place: Bool
    let source_url, retailer, target_room, near_kind: String?
    let boxes: [[Float]]?

    static func parse(_ fields: Fields) throws -> Self {
        guard let payload = try? JSONSerialization.data(withJSONObject:fields), payload.count <= 8192,
              let request = try? JSONDecoder().decode(Self.self, from:payload) else {
            throw BridgeIssue("Provide a name, category, #RRGGBB color, evidence, numeric dimensions in cm and place boolean.")
        }
        _ = try request.item()
        return request
    }

    func item() throws -> Furnishing {
        func validText(_ s:String, maximum:Int) -> Bool {
            !s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && s.count <= maximum &&
            s.rangeOfCharacter(from:.controlCharacters) == nil && !s.contains("://")
        }
        for hint in [target_room,near_kind].compactMap({$0}) {
            guard place, validText(hint,maximum:64), hint.contains(where: { $0.isLetter || $0.isNumber }) else {
                throw BridgeIssue("Use short target_room and near_kind hints only for placement.")
            }
        }
        guard validText(name,maximum:100), Furnishing.kinds.contains(kind),
              ["listed","user","estimated"].contains(evidence),
              retailer.map({ validText($0,maximum:40) }) ?? true else {
            throw BridgeIssue("Check the short item name, category, retailer and dimension evidence.")
        }
        var link = ""
        if let source_url {
            guard let url = try? ProductDraft.link(source_url) else { throw BridgeIssue("Invalid HTTPS product reference.") }
            link = url.absoluteString
        }
        guard evidence != "listed" || !link.isEmpty else { throw BridgeIssue("Listed dimensions require a product URL.") }
        let item = Furnishing(name:name,type:kind,width:width_cm,depth:depth_cm,height:height_cm,color:color,
                              source:"ai",group:retailer ?? "",confidence:evidence,needsCheck:evidence == "estimated",
                              url:link,boxes:boxes)
        guard item.valid else {
            throw BridgeIssue("Check dimensions (0.1 to 1500 cm), #RRGGBB and optional boxes spanning the unit cube.")
        }
        return item
    }

    func deliver() throws -> Fields {
        let payload = try JSONEncoder().encode(self)
        let status = try MCPAccess.sendFurniture(payload)
        switch status {
        case "placed", "review", "saved", "no-space", "full", "room-unknown", "no-fit":
            return ["saved":true,"placed":status == "placed" || status == "review","status":status,
                    "estimated":evidence == "estimated","model":boxes == nil ? "category" : "custom",
                    "message":Self.messages[status] ?? "Saved in the Mac furniture library."]
        case "busy": throw BridgeIssue("Close the open sheet or finish editing in the Mac app before adding furniture.")
        case "failed": throw BridgeIssue("The Mac editor could not save the item. Check local storage and the active design.")
        default: throw BridgeIssue("Open the matching Here or There Mac editor and enable MCP. Check its furniture library before retrying.")
        }
    }

    private static let messages = [
        "placed":"Saved and placed in the active Mac layout. Check fit and clearances visually.",
        "review":"Placed with a collision or boundary warning. Reposition the item in the editor.",
        "room-unknown":"Saved to the library. The requested room or landmark was missing or ambiguous. Drag this saved item into the intended room.",
        "no-fit":"Saved to the library. No position with a clear approach and walking route was found. Check the plan or try a smaller size.",
        "no-space":"Saved to the library. Open a space to place it.",
        "full":"Saved to the library. The current view cannot accept another item."
    ]
}
