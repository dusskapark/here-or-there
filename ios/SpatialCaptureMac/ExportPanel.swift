import SwiftUI

/// Image and model files use the selected view. A project stores every design.
struct ExportPanel: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    private let text = AIText.pick

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            VStack(alignment:.leading,spacing:5) {
                Label(studio.space?.name ?? "",systemImage:"house")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(studio.exportLayoutTitle).font(.title2.bold()).lineLimit(2).truncationMode(.middle)
                    .accessibilityIdentifier("export.layout")
                if let note = studio.exportPreviewNote {
                    Label(note,systemImage:"eye").font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            Divider()
            VStack(alignment:.leading,spacing:9) {
                Text(text("이미지","Image")).font(.headline)
                HStack {
                    Label("PNG",systemImage:Output.png.symbol)
                    Text(studio.plan ? L10n.text("평면") : L10n.text("입체")).foregroundStyle(.secondary)
                    Spacer()
                    saveButton(.png)
                }
            }
            Divider()
            VStack(alignment:.leading,spacing:10) {
                Text(text("3D 모델","3D model")).font(.headline)
                modelRow(.glb)
                modelRow(.usdz)
                Button(text("이 배치 미러링","Mirror this layout"),systemImage:"rectangle.on.rectangle") {
                    dismiss()
                    studio.showAI(.mirror)
                }.buttonStyle(.link).font(.callout)
            }
            Divider()
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text(text("편집 프로젝트","Editable project")).font(.headline)
                    Spacer()
                    Text(studio.backupScope).foregroundStyle(.secondary).font(.callout)
                }.accessibilityElement(children:.combine).accessibilityIdentifier("export.backup")
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Label(".spatialhome",systemImage:Output.archive.symbol)
                        Text(projectDetail).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer(minLength:0)
                    saveButton(.archive)
                }
                Divider()
                if studio.hasCapture || !studio.review.isEmpty {
                    backupRow(.legacyZIP,studio.hasCapture
                              ? text("이전 버전용 · 사진 포함","For older versions · with photos")
                              : text("촬영 원본 선택 필요","Choose original scan first"))
                }
                backupRow(.project,text("촬영 사진 제외","Without scan photos"))
            }
        }.padding(20).frame(width:352)
    }

    private var projectDetail: String {
        if studio.hasCapture {return text("3D 모델과 촬영 원본·사진 포함","3D model, original scan and photos")}
        if studio.needsOriginalForProject {return text("촬영 원본 선택 필요","Choose original scan first")}
        return text("3D 모델 포함 · 연결된 촬영 원본 없음","3D model · No scan attached")
    }

    private func modelRow(_ format: ModelFormat) -> some View {
        let output: Output = format == .glb ? .glb : .usdz
        let type = output.rawValue.uppercased()
        return HStack {
            Label(type,systemImage:output.symbol)
            Spacer()
            Button(text("공유…","Share…")) {
                dismiss()
                studio.shareModel(format)
            }.studioButton().disabled(studio.sharing != nil)
                .accessibilityLabel(text("\(type) 공유…","Share \(type)…"))
                .accessibilityIdentifier("layout.share." + output.rawValue)
            saveButton(output)
        }
    }

    private func backupRow(_ output: Output, _ detail: String) -> some View {
        HStack {
            Label(output.rawValue.uppercased(),systemImage:output.symbol)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
            saveButton(output)
        }
    }

    private func saveButton(_ output: Output) -> some View {
        Button(text("저장…","Save…")) {
            dismiss()
            // Let the toolbar popover release focus before AppKit runs its save panel.
            Task { @MainActor in studio.savePanel(output) }
        }.studioButton()
            .accessibilityLabel(studio.exportCommand(output))
            .accessibilityIdentifier("layout.save." + output.rawValue)
    }
}
