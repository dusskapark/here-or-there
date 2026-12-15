import SwiftUI

struct TemporaryShareSheet: View {
    let studio:Studio
    @Environment(\.dismiss) private var dismiss
    @State private var days=7
    @State private var preview:LayoutPreview?
    @State private var links=[TemporaryLink]()
    @State private var config:SharePublisher?
    @State private var copied:UUID?
    @State private var deleting:TemporaryLink?
    @State private var busy=false
    @State private var issue:String?
    private var history:URL {studio.disk.root.appendingPathComponent("temporary-links.json")}
    private var current:[TemporaryLink] {links.filter{$0.spaceID == studio.space?.id && $0.expiresAt>Date()}}
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Label("임시 링크 공유",systemImage:"link").font(.title2.bold())
            if let preview, let image=NSImage(data:preview.poster) {
                Image(nsImage:image).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:184)
                    .clipShape(.rect(cornerRadius:14)).accessibilityLabel("공유될 배치안")
            }
            Text("링크를 아는 누구나 이 집의 구조와 가구를 볼 수 있습니다. 만료 후에도 이미 저장한 사본과 SNS 카드 이미지는 남을 수 있습니다.")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Text("공유 기간")
                Spacer()
                Picker("공유 기간",selection:$days) {
                    ForEach([3,7,14,30],id:\.self) {Text("\($0)일").tag($0)}
                }.labelsHidden().pickerStyle(.menu).frame(width:105)
            }
            if !current.isEmpty {
                Divider()
                Text("이 공간의 활성 링크").font(.headline)
                ScrollView {
                    VStack(spacing:9) {
                        ForEach(current) { link in
                            HStack {
                                VStack(alignment:.leading) {
                                    Text(link.url.absoluteString).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                    Text("\(link.expiresAt.formatted(date:.abbreviated,time:.shortened)) 만료")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(copied==link.id ? "복사됨" : "복사") {
                                    NSPasteboard.general.clearContents()
                                    if NSPasteboard.general.setString(link.url.absoluteString,forType:.string) {copied=link.id}
                                }.studioButton()
                                Button("공유 중단",role:.destructive) {deleting=link}.studioButton()
                                    .disabled(config==nil)
                            }.studioGroup()
                        }
                    }
                }.frame(height:min(124,CGFloat(current.count)*44))
            }
            if let issue {Text(issue).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)}
            HStack {
                if busy {ProgressView().controlSize(.small)}
                Spacer()
                Button("닫기"){dismiss()}.keyboardShortcut(.cancelAction).studioButton()
                Button("링크 만들기"){publish()}.studioButton(prominent:true)
                    .disabled(config==nil || preview==nil)
            }.controlSize(.large).studioGroup()
        }.padding(24).frame(width:480)
            .disabled(busy).interactiveDismissDisabled(busy)
            .confirmationDialog("이 링크의 공유를 중단할까요?",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}}),presenting:deleting) { link in
                Button("공유 중단",role:.destructive) {revoke(link)}
                Button("취소",role:.cancel) {}
            } message:{_ in Text("이 주소로는 더 이상 볼 수 없습니다. Mac의 배치안과 다른 링크는 유지됩니다.")}
            .task {prepare()}
    }

    private func prepare() {
        do {
            preview=try LayoutPreview(parts:studio.exportParts,plan:studio.plan,floorY:studio.floorY)
            if FileManager.default.fileExists(atPath:history.path) {
                let data=try StudioDisk.read(history,maximum:4<<20)
                links=try JSONDecoder().decode([TemporaryLink].self,from:data).filter{$0.expiresAt>Date()}
            }
            guard FileManager.default.fileExists(atPath:SharePublisher.config.path) else {
                issue="이 Mac에 공유 서비스가 연결되지 않았습니다. 공유용 HTML은 오프라인으로 저장할 수 있습니다."
                return
            }
            config=try SharePublisher.load()
        } catch {issue=error.localizedDescription}
    }
    private func saveLinks() throws {
        try studio.disk.prepare()
        try JSONEncoder().encode(links).write(to:history,options:.atomic)
    }
    private func publish() {
        guard let preview,let config,let space=studio.space,!busy else {return}
        busy=true
        issue=nil
        Task {
            defer {busy=false}
            do {
                let link=try await config.create(preview,days:days,spaceID:space.id)
                links.insert(link,at:0)
                try saveLinks()
            } catch {issue=error.localizedDescription}
        }
    }
    private func revoke(_ link:TemporaryLink) {
        guard let config,!busy else {return}
        busy=true
        issue=nil
        Task {
            defer {busy=false}
            do {
                try await config.revoke(link)
                links.removeAll{$0.id==link.id}
                try saveLinks()
            } catch {issue=error.localizedDescription}
        }
    }
}
