import SwiftUI

/// Dimensions from the linked IKEA Korea specifications. Local reference data
/// only: no price, availability, paid ranking or remote requests when browsing.
enum FurnitureOptions {
    static let products: [Furnishing] = {
        func product(_ name:String, _ type:String, _ w:Float, _ d:Float, _ h:Float,
                     _ color:String, _ slug:String) -> Furnishing {
            Furnishing(name:name,type:type,width:w,depth:d,height:h,color:color,
                       source:"product",url:"https://www.ikea.com/kr/ko/p/\(slug)/")
        }
        return [
            product("TEODORES","chair",46,54,80,"#39393C","teodores-chair-black-00530622"),
            product("ROSENTORP","chair",44,53,91,"#373634","rosentorp-chair-black-60572671"),
            product("SKOGSTA","chair",46,55,94,"#343231","skogsta-chair-black-30544873"),
            product("KLIPPAN","sofa",180,88,66,"#777B80","klippan-2-seat-sofa-vissle-grey-s49010615"),
            product("EKTORP","sofa",218,88,88,"#DECDB8","ektorp-3-seat-sofa-naggen-beige-s49628721"),
            product("MICKE","desk",105,50,75,"#F1F0EA","micke-desk-white-80354276"),
            product("LISABO","table",140,78,74,"#DBB989","lisabo-table-ash-veneer-80365717"),
            product("MALM","bed",166,209,100,"#F3F2EF","malm-bed-frame-high-white-00274924"),
            product("BILLY","shelf",80,28,202,"#F1F0EA","billy-bookcase-white-00522047"),
            product("KALLAX","shelf",76.5,39,76.5,"#F1F0EA","kallax-shelving-unit-white-70351886"),
            product("BRIMNES","wardrobe",78,50,190,"#F1F0EA","brimnes-wardrobe-with-2-doors-white-20400479"),
            product("STÄLL","cabinet",96,17,90,"#F1F0EA","staell-shoe-cabinet-with-4-compartments-white-40530267"),
            product("TRONES","cabinet",52,18,39,"#39393C","trones-shoe-cabinet-storage-black-30397315"),
            product("LOHALS","rug",160,230,1.3,"#BA996C","lohals-rug-flatwoven-natural-30277394")
        ]
    }()

    struct Preview {
        let target: PlacedItem
        let match: Match
        let candidate: PlacedItem
        let mesh: SurfaceMesh
        var showingOriginal = false
    }

    struct Match: Identifiable {
        let item: Furnishing
        let quarterTurn: Bool
        let score: Float
        var warning: String?
        var id: UUID {item.id}
        var width: Float {quarterTurn ? item.depth : item.width}
        var depth: Float {quarterTurn ? item.width : item.depth}

        init?(target:Furnishing, option:Furnishing) {
            guard target.valid, option.valid, option.type == target.type, !option.isFixed,
                  option.id != target.id, target.type != "other", target.type != "appliance" else {return nil}
            func gap(_ width:Float, _ depth:Float) -> SIMD2<Float> {
                [abs(width-target.width)/target.width,abs(depth-target.depth)/target.depth]
            }
            let direct = gap(option.width,option.depth)
            let turned = gap(option.depth,option.width)
            // Some imported GLBs bake the local facing direction into the mesh.
            // Keep the original heading for near-square furniture.
            let rotate = turned.max() + 0.12 < direct.max() && target.type != "chair"
            let footprint = rotate ? turned : direct
            let height = target.type == "rug" ? 0 : abs(option.height-target.height)/target.height
            guard max(footprint.max(),height) <= 0.4 else {return nil}
            item = option
            quarterTurn = rotate
            score = footprint.x + footprint.y + height * 0.5
        }

        func replacing(_ target:PlacedItem) -> PlacedItem {
            let angle = quarterTurn ? (target.angle+90).truncatingRemainder(dividingBy:360) : target.angle
            return PlacedItem(item:placedItem(),x:target.x,z:target.z,angle:angle,elevation:target.elevation)
        }

        func placedItem() -> Furnishing {
            var copy = FurniturePreviews.displayItem(item)
            if products.contains(where:{$0.id == item.id}) {copy.id = UUID()}
            return copy
        }
    }

    static func ranked(for item:Furnishing, inventory:[Furnishing]) -> [Match] {
        var urls = Set([item.url])
        func closest(_ source:[Furnishing]) -> [Match] {
            source.compactMap { f -> Match? in
                guard let match = Match(target:item,option:f),
                      f.url.isEmpty || urls.insert(f.url).inserted else {return nil}
                return match
            }.sorted { $0.score == $1.score ? $0.item.name < $1.item.name : $0.score < $1.score }
        }
        let owned = closest(inventory)
        let store = closest(products)
        // Keep both sources visible even when a home has several similar chairs.
        let localCount = min(owned.count,max(1,3 - store.count))
        return Array(owned.prefix(localCount)) + Array(store.prefix(3-localCount))
    }

    enum Shop: CaseIterable {
        case coupang, ikea
        var title:String { self == .coupang ? AIText.pick("쿠팡","Coupang") : "IKEA" }

        // Only a fixed category leaves the app, when the user opens a link.
        func search(_ item:Furnishing) -> URL? {
            let kinds = ["chair":"의자","sofa":"소파","shelf":"선반","cabinet":"수납장","table":"테이블",
                         "desk":"책상","bed":"침대","wardrobe":"옷장","rug":"러그","appliance":"가전"]
            let base = self == .coupang ? "https://www.coupang.com/np/search" : "https://www.ikea.com/kr/ko/search/"
            var components = URLComponents(string:base)
            components?.queryItems = [URLQueryItem(name:"q",value:kinds[item.type] ?? "가구")]
            return components?.url
        }
    }
}

extension Studio {
    /// The target's picking ID keeps left navigation and inspector anchored
    /// to the same object, including when several placements share an item.
    var canvasParts: [DrawPart] {
        var parts = visible
        guard let preview = replacementPreview, !preview.showingOriginal,
              let i = parts.firstIndex(where:{$0.placementID == preview.target.id}) else {return parts}
        var part = SceneGeometry.furniturePart(preview.candidate,mesh:preview.mesh,floorY:floorY)
        part.placementID = preview.target.id
        parts[i] = part
        return parts
    }

    var canvasWarnings: Set<UUID> {
        var ids = Set(warnings.keys)
        if let preview = replacementPreview, !preview.showingOriginal {
            if preview.match.warning == nil {ids.remove(preview.target.id)}
            else {ids.insert(preview.target.id)}
        }
        return ids
    }

    func alternatives(for item:Furnishing, placement:PlacedItem?) -> [FurnitureOptions.Match] {
        let visible = visibleItems
        var excluded = Set(visible.map(\.item.id))
        // An unlinked scan in this home can depict a model already on the
        // canvas. Only offer such records once explicitly added to inventory.
        if space?.isModel == true {
            let registered = Set(index.inventory.map(\.id))
            excluded.formUnion(captureRecords.lazy.map(\.id).filter {!registered.contains($0)})
        }
        // Pending matches are probably observations of this very piece.
        for suggestion in suggestions where suggestion.id.contains(item.id) ||
            placement?.modelIndex.map(suggestion.modelKeys.contains) == true {
            excluded.formUnion(suggestion.id)
        }
        let choices = FurnitureOptions.ranked(for:item,inventory:shelfItems.filter {!excluded.contains($0.id)})
        guard let placement, !item.isFixed, let index = visible.firstIndex(of:placement) else {return choices}
        // Use the same angle, elevation and collision checks as the actual
        // placement. Never change the selection or write a speculative layout.
        var trial = visible
        let checked = choices.map { match in
            var result = match
            let candidate = match.replacing(placement)
            trial[index] = candidate
            result.warning = Measurements.warnings(trial,room:space?.room,sampleLayout:sampleLayout,only:candidate.id)[candidate.id]
            return result
        }
        return checked.filter {$0.warning == nil} + checked.filter {$0.warning != nil}
    }
}

struct FurnitureAlternatives: View {
    let studio: Studio
    let item: Furnishing
    let placement: PlacedItem?
    private let text = AIText.pick

    var body: some View {
        let options = studio.alternatives(for:item,placement:placement)
        HStack {
            Text(text("현재 크기","Current size")).font(.callout).foregroundStyle(.primary.opacity(0.75))
            Spacer(minLength:3)
            Text(item.dimensions).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.80)
        }
        if item.isFixed {
            Label(text("고정 가구는 비교만 가능합니다.","Fixed items can only be compared."),systemImage:"lock")
                .font(.callout).foregroundStyle(.secondary)
        }
        Divider()
        if !options.isEmpty {
            if placement != nil && !item.isFixed {
                Label(text("후보를 눌러 공간에서 미리 보기","Select to preview in the room"),systemImage:"eye")
                    .font(.callout.weight(.medium))
            } else {
                Text(text("크기가 비슷한 가구","Similar sizes")).font(.headline)
            }
            ForEach(options) { option in
                suggestion(option)
            }
            Text(text("제품 외형은 치수를 기준으로 만든 모형입니다.","Product models approximate the listed dimensions."))
                .font(.caption).foregroundStyle(.primary.opacity(0.72)).fixedSize(horizontal:false,vertical:true)
            Divider()
        } else {
            Text(text("크기가 비슷한 추천 가구가 없습니다.","No close size matches."))
                .font(.callout).foregroundStyle(.secondary)
        }
        Text(text("매장에서 더 찾기","Search stores")).font(.headline)
        HStack(spacing:10) {
            ForEach(FurnitureOptions.Shop.allCases,id:\.self) { shop in
                if let url = shop.search(item) {
                    Link(destination:url) {
                        HStack {Text(shop.title); Image(systemName:"arrow.up.right").font(.caption)}
                            .frame(maxWidth:.infinity)
                    }.studioButton().controlSize(.large)
                }
            }
        }
    }

    private func difference(_ name:String,_ delta:Float) -> String {
        let value = delta.formatted(.number.sign(strategy:.always(includingZero:false)).precision(.fractionLength(0...1)))
        return name + " " + value
    }

    private func suggestion(_ match:FurnitureOptions.Match) -> some View {
        let option = match.item
        let source = FurnitureOptions.products.contains(where:{$0.id == option.id}) ? "IKEA" : L10n.text("내 가구")
        let changes = [difference(text("가로","W"),match.width-item.width),
                       difference(text("깊이","D"),match.depth-item.depth),
                       difference(text("높이","H"),option.height-item.height)]
        let canPreview = placement != nil && !item.isFixed
        let preview = studio.replacementPreview
        let selected = preview?.match.id == option.id && preview?.showingOriginal == false
        let link = try? ProductDraft.link(option.url)
        let content = VStack(alignment:.leading,spacing:9) {
            HStack(spacing:10) {
                FurnitureThumbnail(item:option).frame(width:54,height:46)
                VStack(alignment:.leading,spacing:3) {
                    Text(source).font(.callout).foregroundStyle(.primary.opacity(0.75))
                    Text(option.displayTitle).fontWeight(.semibold).lineLimit(2)
                    Text(option.dimensions).font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength:0)
                if selected {
                    Image(systemName:"checkmark.circle.fill").font(.title3).foregroundStyle(.tint)
                }
            }.padding(.trailing,link != nil ? 24 : 0)
            if match.quarterTurn {
                Label(text("90° 돌려서 비교","Compare with a 90° turn"),systemImage:"rotate.left")
                    .font(.callout).foregroundStyle(.primary.opacity(0.75))
            }
            Text(changes.joined(separator:" · ") + " cm").monospacedDigit().font(.callout)
                .foregroundStyle(.primary.opacity(0.78)).lineLimit(1).minimumScaleFactor(0.82)
            if let warning = match.warning {
                Label(warning,systemImage:"exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            } else if placement != nil && !item.isFixed {
                Label(L10n.text("감지된 겹침 없음"),systemImage:"checkmark.circle.fill")
                    .font(.callout).foregroundStyle(.green)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
            .padding(11).contentShape(Rectangle())
        return VStack(spacing:0) {
            if canPreview, let placement {
                Button {
                    studio.previewReplacement(placement,with:match)
                } label: {content}
                .buttonStyle(AlternativeButtonStyle(selected:selected))
                .accessibilityIdentifier("furniture.preview." + option.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(text("이 위치에서 미리 보기","Preview at this position"))
            } else {
                content
                if !item.isFixed, studio.space != nil {
                    Button(text("공간에 놓기","Place in space")) {
                        studio.beginPlacement(match.placedItem())
                    }.studioButton().disabled(studio.busy || !studio.canPersist).padding(.bottom,10)
                }
            }
        }
        .background(.primary.opacity(0.065),in:RoundedRectangle(cornerRadius:12))
        .overlay(alignment:.topTrailing) {
            if let link {
                Link(destination:link) {
                    Image(systemName:"arrow.up.right.square").font(.title3)
                        .frame(width:30,height:30).contentShape(Rectangle())
                }.help(L10n.text("상품 페이지 열기"))
                    .accessibilityLabel(option.displayTitle + " " + L10n.text("상품 페이지 열기"))
                    .padding(5)
            }
        }
    }
}

private struct AlternativeButtonStyle: ButtonStyle {
    let selected: Bool
    @State private var hovered = false

    func makeBody(configuration:Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius:12)
        configuration.label
            .background(Color.accentColor.opacity(selected ? 0.18 : configuration.isPressed ? 0.14 : hovered ? 0.08 : 0),in:shape)
            .overlay(shape.strokeBorder(Color.accentColor.opacity(selected ? 0.95 : hovered ? 0.5 : 0),
                                        lineWidth:selected ? 1.5 : 1))
            .onHover {hovered = $0}
    }
}

struct ReplacementActions: View {
    let studio: Studio
    let preview: FurnitureOptions.Preview
    private let text = AIText.pick

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                Image(systemName:"eye").foregroundStyle(.tint)
                Text(preview.showingOriginal ? text("원래 가구 표시 중","Showing original") :
                        text("\(preview.match.item.displayTitle) 미리보기","Previewing \(preview.match.item.displayTitle)"))
                    .lineLimit(1).truncationMode(.middle).font(.callout.weight(.semibold))
            }
            if studio.layer == .original {
                Text(text("확정하면 이 공간의 새 배치안 ‘\(studio.nextDesignName())’에 적용됩니다.","Confirm to apply in a new layout, “\(studio.nextDesignName())”, in this space."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing:10) {
                Button(L10n.text("취소")) {studio.cancelReplacement()}
                    .keyboardShortcut(.cancelAction).studioButton()
                    .accessibilityIdentifier("furniture.preview.cancel")
                Button {
                    studio.confirmReplacement(preview.candidate.id)
                } label: {
                    Text(text("교체 확정","Confirm replacement")).frame(maxWidth:.infinity)
                }.studioButton(prominent:true)
                    .disabled(preview.showingOriginal || !studio.canPersist || studio.busy)
                    .accessibilityIdentifier("furniture.preview.confirm")
            }.controlSize(.large)
        }.padding(.horizontal,16).padding(.vertical,12)
    }
}
