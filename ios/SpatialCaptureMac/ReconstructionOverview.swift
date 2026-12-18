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
                    metric(text("촬영 구간","Sections"),text("\(count)개","\(count)"))
                    Divider()
                }
                if let area = metrics.floorAreaM2, area > 0 {
                    metric(text("바닥 면적","Floor area"),area.formatted(.number.precision(.fractionLength(0...1))) + " m²")
                    Divider()
                }
                let placed = studio.visibleItems.count
                metric(text("배치된 가구","Placed"),text("\(placed)개","\(placed)"))
            }
            .fixedSize(horizontal:false,vertical:true).padding(.vertical,12)
            .background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
        }
        if metrics.adjustedOutline || (metrics.unsampledRegions ?? 0) > 0 || metrics.estimatedStairs || metrics.estimatedLoft {
            checks
        }
        if !space.candidates.isEmpty {captures}
    }

    private func metric(_ name: String, _ value: String) -> some View {
        VStack(spacing:5) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity).accessibilityElement(children:.combine)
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
                    row("square.dashed",text("바닥 평면 보기","View floor plan"),floorNote,active:studio.plan && !studio.loft) {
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
                        row("stairs",title,note,active:studio.framingLoft) {
                            studio.inspectHome(.loft)
                        }.accessibilityIdentifier("home.loft")
                    } else {
                        Label(note,systemImage:"stairs").font(.callout).padding(10)
                    }
                }
            }.background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
        }
    }

    private var captures: some View {
        VStack(alignment:.leading,spacing:10) {
            Text(text("촬영 기록","Capture records")).font(.headline)
            let count = studio.unclassifiedCount
            let matches = studio.suggestions.count
            VStack(spacing:0) {
                if count > 0 {
                    row("tray",text("미분류 \(count)개 정리","Review \(count) unclassified"),nil) {
                        studio.reviewUnclassified()
                    }.accessibilityIdentifier("home.unclassified")
                }
                if matches > 0 {
                    if count > 0 {Divider().padding(.leading,40)}
                    row("square.stack.3d.up",text("같은 가구 후보 \(matches)쌍","Possible matches (\(matches))"),nil) {
                        studio.showSuggestions()
                    }.accessibilityIdentifier("home.suggestions")
                }
            }.background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
            if count > 0 {
                Text(text("미분류는 소유자를 정하지 않은 촬영 기록입니다. 같은 가구가 여러 번 찍히면 기록이 여러 개일 수 있어요.",
                          "Unclassified records have no assigned owner. One piece of furniture can appear in several scans."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Button(text("촬영 기록 전체 보기","All capture records")) {studio.showReview()}
                .buttonStyle(.link).font(.callout)
        }
    }

    private func row(_ icon: String, _ title: String, _ note: String?, active: Bool = false,
                     action: @escaping () -> Void) -> some View {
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
