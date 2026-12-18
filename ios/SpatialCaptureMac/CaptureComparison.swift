import SwiftUI

/// The sidebar filters the full library. This strip keeps the records under
/// review together even when a different section is selected in that sidebar.
struct CaptureComparison: View {
    let studio: Studio
    let link: CaptureLink
    private let text = AIText.pick

    var body: some View {
        let items = link.comparison
        let count = items.count
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                Text(link.target.item.displayTitle).font(.title2.bold()).lineLimit(1)
                Text(text("촬영 \(count)개 비교","Compare \(count) captures"))
                    .font(.headline).foregroundStyle(.secondary).fixedSize()
                Spacer(minLength:0)
                let all = items.allSatisfy {link.picked.contains($0.id)}
                Button(all ? text("전체 해제","Deselect all") : text("전체 선택","Select all")) {
                    for item in items where link.picked.contains(item.id) == all {
                        link.toggle(item.id)
                    }
                }.buttonStyle(.link).accessibilityIdentifier("capture.compare.all")
            }
            GeometryReader {geometry in
                let width = geometry.size.width
                let columns = min(count,max(2,Int((width + 12) / 190)))
                let height = geometry.size.height
                ScrollViewReader {proxy in
                    ScrollView {
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:columns),
                                  alignment:.leading,spacing:12) {
                            ForEach(items) {item in
                                tile(item,height:height).id(item.id)
                            }
                        }
                    }
                    .scrollDisabled(items.count <= columns)
                    .onChange(of:link.selected,initial:true) {_,id in
                        if items.count > columns, let id, items.contains(where:{$0.id == id}) {
                            proxy.scrollTo(id)
                        }
                    }
                }
            }.frame(height:218)
        }
        .padding(.horizontal,20).padding(.vertical,16)
        .background(Color(white:0.115))
    }

    private func tile(_ item:Furnishing, height:CGFloat) -> some View {
        let active = link.selected == item.id
        let checked = link.picked.contains(item.id)
        let title = [item.displayGroup,item.displayTitle].filter{!$0.isEmpty}.joined(separator:" · ")
        let photos = studio.reviewPhotos[item.id]?.count ?? 0
        return VStack(alignment:.leading,spacing:8) {
            Toggle(isOn:Binding(get:{link.picked.contains(item.id)},set:{_ in link.toggle(item.id)})) {
                Text(title).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .toggleStyle(.checkbox).disabled(!link.canPick(item.id))
            .accessibilityIdentifier("capture.compare.include.\(item.id)")
            Button {
                link.reveal(item.id)
            } label: {
                VStack(alignment:.leading,spacing:8) {
                    CaptureThumbnail(studio:studio,item:item,ordinal:link.previewOrdinals[item.id],pixels:960,compare:true)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                    HStack(spacing:4) {
                        if link.picked.first == item.id {
                            Label(text("분류 기준","Primary"),systemImage:"pin.fill")
                                .foregroundStyle(.mint).accessibilityIdentifier("capture.compare.primary")
                        } else if active {
                            Text(text("보는 중","Viewing")).foregroundStyle(.primary.opacity(0.84))
                        }
                        Spacer(minLength:0)
                        Text(photos > 0 ? text("사진 \(photos)장","\(photos) photos") : text("사진 없음","No photo"))
                    }.font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(item.dimensions).font(.callout.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.73).foregroundStyle(.primary.opacity(0.86))
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(text("\(title) 상세 보기","Show details of \(title)"))
            .accessibilityValue(link.picked.first == item.id ? text("분류 기준","Primary capture") : "")
            .accessibilityIdentifier("capture.compare.photo.\(item.id)")
            .accessibilityAddTraits(active ? .isSelected : [])
        }
        .padding(10).frame(maxWidth:.infinity).frame(height:height)
        .background(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.055),
                    in:RoundedRectangle(cornerRadius:14))
        .overlay {
            RoundedRectangle(cornerRadius:14)
                .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.1),lineWidth:active ? 2 : 1)
        }
        .opacity(checked || active ? 1 : 0.8)
    }
}
