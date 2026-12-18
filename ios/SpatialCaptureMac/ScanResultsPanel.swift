import SwiftUI

/// These are source files. Opening a result creates a separate, editable space.
struct ScanResultsPanel: View {
    let studio: Studio
    private let text = AIText.pick
    @State private var jobs: [LocalModelJob] = []
    @State private var loaded = false
    @State private var problem: String?
    @State private var refreshID = UUID()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(text("복원된 공간","Reconstructed spaces")).font(.headline).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("studio.results")
                Spacer()
                Button(text("새로고침","Refresh"), systemImage:"arrow.clockwise") { refreshID = UUID() }
                    .help(text("새로고침","Refresh"))
                Button(text("결과 폴더 열기","Show Results Folder"), systemImage:"folder") {
                    do {
                        try LocalModelJob.checkFolder(LocalModelJob.root,create:true)
                        openFolder(LocalModelJob.root)
                    } catch { studio.error = error.localizedDescription }
                }.help(text("결과 폴더 열기","Show Results Folder"))
            }
            .labelStyle(.iconOnly).buttonStyle(.plain)
            .padding(.horizontal,18).padding(.vertical,14)
            Divider()
            if let space = studio.space, !jobs.isEmpty || problem != nil {
                HStack(spacing:12) {
                    returnButton(space).buttonStyle(.bordered)
                    Text(studio.layoutTitle).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    Button(AIText.openFiles,systemImage:"square.and.arrow.down") {studio.openPanel()}
                        .buttonStyle(.link)
                }.padding(.horizontal,18).padding(.vertical,11)
                Divider()
            }
            if let problem {
                ContentUnavailableView {
                    Label(text("결과를 읽지 못했습니다","Couldn’t load results"),systemImage:"exclamationmark.triangle")
                } description: { Text(problem) } actions: {
                    Button(text("다시 시도","Try Again")) { refreshID = UUID() }
                }
            } else if !loaded {
                ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if jobs.isEmpty {
                emptyResults
            } else {
                results
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .task(id:refreshID) {
            // Results may also be written by an external MCP client.
            repeat {
                do {
                    let next = try await Task.detached(priority:.utility) { try LocalModelJob.list() }.value
                    guard !Task.isCancelled else {return}
                    if next.map(\.id) != jobs.map(\.id) || next.map(\.date) != jobs.map(\.date) { jobs = next }
                    loaded = true
                    problem = nil
                } catch {
                    if !Task.isCancelled { problem = error.localizedDescription }
                    return
                }
                do {try await Task.sleep(for:.seconds(2))} catch {return}
            } while !Task.isCancelled
        }
        .onChange(of:studio.projectProgress) { old,new in
            if old != nil, new == nil {refreshID = UUID()}
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            refreshID = UUID()
        }
    }

    private func returnButton(_ space: Space) -> some View {
        Button {studio.returnToCanvas()} label: {
            Label(text("\(space.name)로 돌아가기","Back to \(space.name)"),systemImage:"arrow.left")
                .lineLimit(1).truncationMode(.middle)
        }.accessibilityIdentifier("results.backToSpace")
    }

    // The inspector collapses while this view appears. Native content-unavailable
    // actions avoid a glass hosting view relaying out during that transition.
    private var emptyResults: some View {
        ContentUnavailableView {
            Label(studio.projectProgress == nil ? text("아직 복원 결과가 없습니다","No scan results yet") :
                  text("공간을 복원하고 있습니다","Reconstruction in progress"),systemImage:"square.3.layers.3d")
        } description: {
            Text(studio.projectProgress != nil
                 ? text("복원이 끝나면 여기에 표시됩니다.","Your space will appear here when the scan is ready.")
                 : text("이 Mac에서 촬영 ZIP을 복원하거나 AI로 보완한 모델이 여기에 표시됩니다. 저장한 배치안은 ‘내 공간’에 그대로 있습니다.",
                        "Models reconstructed from scans or refined with AI on this Mac appear here. Your saved layouts are in My Spaces."))
        } actions: {
            if let space = studio.space {
                returnButton(space).buttonStyle(.borderedProminent).controlSize(.large)
            }
            if studio.projectProgress == nil {
                Button(AIText.openFiles) {studio.openPanel()}.buttonStyle(.bordered).controlSize(.large)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    private var results: some View {
        let scans = LocalModelJob.scans(jobs)
        let other = jobs.filter { $0.receipt?.kind != "zip" }
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:18) {
                Text(text("이 Mac에서 복원하거나 AI로 보완한 3D 모델입니다. 새 공간으로 추가하거나, 배치만 바꾸려면 캔버스로 돌아가 ＋를 누르세요.",
                          "These are models reconstructed or refined with AI on this Mac. Add one as a new space, or return to the canvas and use + for a new layout."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                ForEach(scans) { scan in
                    scanGroup(scan)
                }
                if !other.isEmpty {
                    Text(text("기타 3D 파일","Other 3D Files")).font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(other) { row($0) }
                }
            }.frame(maxWidth:760).padding(18).frame(maxWidth:.infinity)
        }
    }

    @ViewBuilder private func scanGroup(_ scan: LocalModelJob.Scan) -> some View {
        if let first = scan.newest {
            VStack(alignment:.leading,spacing:0) {
                if first.isHome {
                    ResultPreview(job:first)
                }
                VStack(alignment:.leading,spacing:12) {
                    if first.isHome {
                        HStack(alignment:.top,spacing:6) {
                            VStack(alignment:.leading,spacing:4) {
                                Text(first.label).font(.title3.weight(.semibold))
                                Text(first.summary).font(.callout)
                                date(first)
                            }.accessibilityElement(children:.combine)
                            Spacer(minLength:0)
                            actions(first)
                        }
                        if !first.reviewNotes.isEmpty { notes(first) }
                        AddResultSpace(studio:studio,job:first,featured:true)
                    } else {
                        Text(text("촬영 구간","Scan sections")).font(.headline)
                        date(first)
                    }
                    if scan.versions.count > 1 {
                        Divider()
                        DisclosureGroup(text("이전 버전 \(scan.versions.count-1)개","Earlier versions (\(scan.versions.count-1))")) {
                            ForEach(scan.versions.dropFirst()) { row($0).padding(.top,10) }
                        }
                    }
                    if !scan.sections.isEmpty {
                        if first.isHome { Divider() }
                        if first.isHome || scan.sections.count > 1 {
                            DisclosureGroup(text("구간별 새 공간 만들기 (\(scan.sections.count))","Add individual spaces (\(scan.sections.count))")) {
                                sectionRows(scan)
                            }
                        } else { sectionRows(scan) }
                    }
                }.padding(14)
            }
            .background(.quaternary.opacity(0.55),in:.rect(cornerRadius:16))
            .clipShape(.rect(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(.primary.opacity(0.09)))
            .accessibilityElement(children:.contain)
        }
    }

    @ViewBuilder private func sectionRows(_ scan:LocalModelJob.Scan) -> some View {
        if let batch = scan.batch {
            Button(text("새 공간 \(batch.count)개로 각각 추가","Add \(batch.count) Separate Spaces")) {
                Task { await studio.openDrafts(batch) }
            }.controlSize(.small).studioButton().padding(.top,10).disabled(studio.busy || !studio.canPersist)
        }
        ForEach(scan.sections) { row($0).padding(.top,8) }
    }

    private func date(_ job:LocalModelJob) -> some View {
        Text(job.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
    }

    private func row(_ job:LocalModelJob) -> some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                VStack(alignment:.leading,spacing:3) {
                    Text(job.label).font(.body.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                    date(job)
                }
                Spacer(minLength:0)
                AddResultSpace(studio:studio,job:job)
                actions(job)
            }
            if !job.reviewNotes.isEmpty { notes(job) }
        }
    }

    private func notes(_ job:LocalModelJob) -> some View {
        DisclosureGroup(text("확인할 사항","Things to check")) {
            VStack(alignment:.leading,spacing:6) {
                ForEach(job.reviewNotes,id:\.self) { note in
                    Text(note).fixedSize(horizontal:false,vertical:true)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,5)
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func actions(_ job:LocalModelJob) -> some View {
        Menu {
            if job.receipt?.kind == "zip" {
                Button(text("사진 없이 새 공간으로 추가","Add as New Space Without Photos")) {
                    Task {await studio.open(job.model,resultName:job.label)}
                }.disabled(studio.busy || !studio.canPersist)
            }
            Button(text("Finder에서 보기","Show in Finder")) {openFolder(job.folder)}
            Divider()
            Button(text("작업 ID 복사","Copy Job ID")) {
                NSPasteboard.general.clearContents()
                if !NSPasteboard.general.setString(job.id.uuidString,forType:.string) {
                    studio.error = text("복사하지 못했습니다.","Couldn’t copy the job ID.")
                }
            }
        } label: {
            Image(systemName:"ellipsis.circle").font(.title3).frame(width:24,height:24)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(text("\(job.label) 추가 작업","More actions for \(job.label)"))
    }

    private func openFolder(_ url:URL) {
        if !NSWorkspace.shared.open(url) {
            studio.error = text("결과 폴더를 열 수 없습니다.","Couldn’t open the results folder.")
        }
    }
}

private struct AddResultSpace: View {
    let studio: Studio
    let job: LocalModelJob
    var featured = false
    @State private var showing = false
    private let text = AIText.pick

    var body: some View {
        Button(text("새 공간으로 추가…","Add as New Space…"),systemImage:"house") {showing = true}
            .controlSize(featured ? .large : .small).studioButton(prominent:featured)
            .disabled(studio.busy || !studio.canPersist)
            .accessibilityHint(job.label)
            .accessibilityIdentifier("results.addSpace")
            .popover(isPresented:$showing) {
                ResultSpaceForm(studio:studio,job:job)
            }
    }
}

private struct ResultSpaceForm: View {
    let studio: Studio
    let job: LocalModelJob
    @Environment(\.dismiss) private var dismiss
    @State private var source: DraftSource?
    @State private var name = ""
    @State private var problem: String?
    private let text = AIText.pick
    private var withPhotos: Bool { job.receipt?.kind == "zip" }
    private var clean: String { name.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var invalid: Bool { clean.isEmpty || clean.count > 240 || studio.index.spaces.contains { $0.name == clean } }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Label(text("새 공간으로 추가","Add as New Space"),systemImage:"house").font(.title2.weight(.semibold))
            VStack(alignment:.leading,spacing:6) {
                Label(withPhotos ? text("복원한 3D 모델과 촬영 사진","Reconstructed 3D model and scan photos")
                                 : text("3D 모델만 가져오기","3D model only"), systemImage:"cube")
                    .font(.headline)
                Text(text("‘내 공간’에 별도로 저장합니다. 기존 공간에서 편집한 배치안은 복사되지 않습니다.",
                          "Saved separately in My Spaces. Layouts edited in other spaces are not copied."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            if let problem {
                Text(problem).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            } else if withPhotos && source == nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(text("촬영 원본 확인 중…","Checking the original scan…"))
                }
            } else {
                VStack(alignment:.leading,spacing:6) {
                    Text(text("새 공간 이름","New space name")).font(.headline)
                    TextField(text("공간 이름","Space name"),text:$name).textFieldStyle(.roundedBorder).controlSize(.large)
                        .accessibilityIdentifier("results.spaceName")
                    if invalid {
                        Text(text("중복되지 않는 이름을 240자 이내로 입력하세요.","Enter a unique name up to 240 characters."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            HStack {
                Spacer()
                Button(L10n.text("취소")) {dismiss()}.keyboardShortcut(.cancelAction).studioButton()
                Button(text("공간 추가","Add Space")) {
                    let title = clean, draft = source
                    dismiss()
                    Task {
                        if let draft {await studio.openDraft(draft,named:title)}
                        else {await studio.open(job.model,resultName:title)}
                    }
                }.keyboardShortcut(.defaultAction).studioButton(prominent:true)
                    .disabled(invalid || studio.busy || !studio.canPersist || (withPhotos && source == nil))
                    .accessibilityIdentifier("results.confirmSpace")
            }.controlSize(.large)
        }.padding(20).frame(width:344)
            .task(id:job.id) {
                do {
                    if withPhotos {
                        let draft = try await Task.detached(priority:.userInitiated) {try DraftSource([job])}.value
                        guard !Task.isCancelled else {return}
                        source = draft
                    }
                    name = studio.index.nextSpaceName(source?.proposedName ?? job.label)
                } catch {
                    if !Task.isCancelled {problem = error.localizedDescription}
                }
            }
    }
}
