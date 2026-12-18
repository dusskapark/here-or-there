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
                    Text(text("프로젝트 백업","Project backup")).font(.headline)
                    Spacer()
                    Text(studio.backupScope).foregroundStyle(.secondary).font(.callout)
                }.accessibilityElement(children:.combine).accessibilityIdentifier("export.backup")
                if studio.hasCapture || !studio.review.isEmpty {
                    backupRow(.archive,studio.hasCapture
                              ? text("촬영 원본·사진 포함","Original scan and photos")
                              : text("촬영 원본 선택 필요","Choose original scan first"))
                }
                backupRow(.project,text("촬영 사진 제외","Without scan photos"))
            }
        }.padding(20).frame(width:352)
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
