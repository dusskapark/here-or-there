import SwiftUI

extension Studio {
    enum HomeView {case overview, floor, loft}

    func inspectHome(_ view: HomeView) {
        guard space?.reconstruction != nil, view != .loft || supportsLoft else {return}
        high = false
        plan = view == .floor
        loft = view == .loft
        fit(framingLoft:view == .loft)
    }

    var unclassifiedCount: Int {captureRecords.filter {$0.owner == nil}.count}

    func reviewUnclassified() {
        showReview()
        filterCapture(CaptureFilter(owner:.unset))
    }

    func showSuggestions() {
        selection = nil
        browsingRoom = true
        panel = .properties
        showingSuggestions = true
    }
}

struct ReconstructionOverview: View {
    let studio: Studio
    let space: Space
    let metrics: HomeMetrics
    private let text = AIText.pick

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Label(text("복원 완료","Reconstruction complete"),systemImage:"checkmark.circle.fill")
                .font(.callout.weight(.medium)).foregroundStyle(.green)
            Text(space.name).font(.title2.bold()).lineLimit(2)
            HStack(spacing:0) {
                if let count = metrics.sections, count > 0 {
                    SpaceMetric(text("촬영 구간","Sections"),text("\(count)개","\(count)"))
                    Divider()
                }
                if let area = metrics.floorAreaM2, area > 0 {
                    SpaceMetric(text("바닥 면적","Floor area"),area.formatted(.number.precision(.fractionLength(0...1))) + " m²")
                    Divider()
                }
                let placed = studio.visibleItems.count
                SpaceMetric(text("배치된 가구","Placed"),text("\(placed)개","\(placed)"))
            }
            .fixedSize(horizontal:false,vertical:true).padding(.vertical,12)
            .background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
        }
        if metrics.adjustedOutline || (metrics.unsampledRegions ?? 0) > 0 || metrics.estimatedStairs || metrics.estimatedLoft {
            checks
        }
    }

    private var floorNote: String {
        var notes = [String]()
        if metrics.adjustedOutline {notes.append(text("외곽 보정","Adjusted outline"))}
        if let n = metrics.unsampledRegions, n > 0 {
            notes.append(text("마감 미확인 \(n)곳",n == 1 ? "1 unverified finish" : "\(n) unverified finishes"))
        }
        return notes.joined(separator:" · ")
    }

    private var checks: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(text("확인할 곳","Check the model")).font(.headline)
                Spacer()
                if studio.plan || studio.loft || studio.high {
                    Button(text("전체 보기","Overview")) {studio.inspectHome(.overview)}
                        .buttonStyle(.link).font(.callout).accessibilityIdentifier("home.overview")
                }
            }
            VStack(spacing:0) {
                if !floorNote.isEmpty {
                    OverviewRow(icon:"square.dashed",title:text("바닥 평면 보기","View floor plan"),note:floorNote,active:studio.plan && !studio.loft) {
                        studio.inspectHome(.floor)
                    }.accessibilityIdentifier("home.floor")
                }
                if metrics.estimatedStairs || metrics.estimatedLoft {
                    if !floorNote.isEmpty {Divider().padding(.leading,40)}
                    let stairs = metrics.estimatedStairs
                    let title = stairs ? text("계단 보기","View stairs") : text("다락 보기","View loft")
                    let note = stairs ? text("위쪽 계단은 추정한 형태입니다.","The upper flight is estimated.") :
                        text("다락 높이는 추정값입니다.","The loft height is estimated.")
                    if studio.supportsLoft {
                        OverviewRow(icon:"stairs",title:title,note:note,active:studio.framingLoft) {
                            studio.inspectHome(.loft)
                        }.accessibilityIdentifier("home.loft")
                    } else {
                        Label(note,systemImage:"stairs").font(.callout).padding(10)
                    }
                }
            }.background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
        }
    }
}

private struct SpaceMetric: View {
    let name: String
    let value: String
    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }

    var body: some View {
        VStack(spacing:5) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity).accessibilityElement(children:.combine)
    }
}

/// A placement can exist without a scan and several scans can refer to one item.
/// Keep the original readings separate from the deduplicated review list.
struct CaptureOverview: View {
    let studio: Studio
    private let text = AIText.pick

    var body: some View {
        let placed = studio.visibleItems.count
        let scans = studio.review.count
        let records = studio.captureRecords.count
        let count = studio.unclassifiedCount
        let matches = studio.suggestions.count
        VStack(alignment:.leading,spacing:10) {
            if studio.space?.reconstruction == nil {
                HStack(spacing:0) {
                    SpaceMetric(text("배치된 가구","Placed items"),text("\(placed)개","\(placed)"))
                    Divider()
                    SpaceMetric(text("촬영 가구","Captured items"),text("\(records)개","\(records)"))
                }.fixedSize(horizontal:false,vertical:true).padding(.vertical,12)
                    .background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
            }
            HStack {
                Text(text("촬영 기록 \(scans)개","Capture records (\(scans))")).font(.headline)
                Spacer()
                Button(text("가구 목록 보기","View items")) {studio.showReview()}
                    .buttonStyle(.link).font(.callout).accessibilityIdentifier("home.captures")
            }
            Text(records < scans ?
                 text("같은 가구를 여러 번 찍은 기록을 합쳐 가구 \(records)개로 정리했습니다.",
                      "Repeated captures have been merged into \(records) items.") :
                 text("같은 가구를 여러 번 찍으면 기록이 여러 개 생깁니다. 배치하지 않은 가구도 포함됩니다.",
                      "Records include unplaced items and repeated scans of the same piece."))
                .font(.callout).foregroundStyle(.primary.opacity(0.77)).fixedSize(horizontal:false,vertical:true)
            VStack(spacing:0) {
                if matches > 0 {
                    OverviewRow(icon:"square.stack.3d.up",title:text("같은 가구 후보 \(matches)건","Possible matches (\(matches))")) {
                        studio.showSuggestions()
                    }.accessibilityIdentifier("home.suggestions")
                }
                if count > 0 {
                    if matches > 0 {Divider().padding(.leading,40)}
                    OverviewRow(icon:"tray",title:text("미분류 \(count)개 정리","Review \(count) unclassified"),
                                note:text("소유자를 정하지 않은 촬영 가구","Captured items without an owner")) {
                        studio.reviewUnclassified()
                    }.accessibilityIdentifier("home.unclassified")
                }
            }.background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
        }
    }
}

private struct OverviewRow: View {
    let icon: String
    let title: String
    var note: String?
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:icon).foregroundStyle(.tint).frame(width:20)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).fontWeight(.medium)
                    if let note {Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
                }
                Spacer(minLength:0)
                Image(systemName:active ? "scope" : "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .padding(10).contentShape(Rectangle())
            .background(Color.accentColor.opacity(active ? 0.17 : 0),in:RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.plain)
    }
}
