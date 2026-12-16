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
                Text(AIText.results).font(.headline).accessibilityAddTraits(.isHeader)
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
                ClosePanelButton(studio:studio)
            }
            .labelStyle(.iconOnly).buttonStyle(.plain)
            .padding(.horizontal,18).padding(.vertical,14)
            Divider()
            if let problem {
                ContentUnavailableView {
                    Label(text("결과를 읽지 못했습니다","Couldn’t load results"),systemImage:"exclamationmark.triangle")
                } description: { Text(problem) } actions: {
                    Button(text("다시 시도","Try Again")) { refreshID = UUID() }
                }
            } else if !loaded {
                ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if jobs.isEmpty {
                ContentUnavailableView {
                    Label(text("아직 복원 결과가 없습니다","No scan results yet"),systemImage:"square.3.layers.3d")
                } description: {
                    Text(studio.projectProgress != nil
                         ? text("복원이 끝나면 여기에 표시됩니다.","Your space will appear here when the scan is ready.")
                         : text("iPhone에서 촬영한 ZIP 파일을 열어 공간을 복원하세요.",
                                "Open a scan ZIP from your iPhone to reconstruct a space."))
                } actions: {
                    if studio.projectProgress == nil {
                        Button(text("파일 열기…","Open File…")) { studio.openPanel() }.studioButton(prominent:true)
                    }
                }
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

    private var results: some View {
        let scans = LocalModelJob.scans(jobs)
        let other = jobs.filter { $0.receipt?.kind != "zip" }
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:18) {
                Text(text("사본을 열면 ‘내 공간’에 새 공간이 추가됩니다. 기존 배치는 그대로 유지됩니다.",
                          "Open a copy to add it to My Spaces. Your existing layouts stay unchanged."))
                    .font(.callout).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal:false,vertical:true)
                ForEach(scans) { scan in
                    scanGroup(scan)
                }
                if !other.isEmpty {
                    Text(text("기타 3D 파일","Other 3D Files")).font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(other) { row($0) }
                }
            }.padding(16)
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
                        Button(text("사본 열기","Open Copy")) { edit(first) }
                            .controlSize(.large).studioButton(prominent:true)
                            .help(text("촬영 사진이 연결된 새 공간을 만듭니다.","Create a new space with its scan photos linked."))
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
                            DisclosureGroup(text("구간별로 열기 (\(scan.sections.count))","Individual sections (\(scan.sections.count))")) {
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
            Button(text("공간 \(batch.count)개로 따로 열기","Open as \(batch.count) Separate Spaces")) {
                Task { await studio.openDrafts(batch) }
            }.controlSize(.small).studioButton().padding(.top,10)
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
                Button(text("사본 열기","Open Copy")) { edit(job) }.controlSize(.small).studioButton()
                    .accessibilityHint(job.label)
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
                Button(text("사진 없이 3D 파일 열기","Open 3D File Without Photos")) {Task {await studio.open(job.model)}}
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

    private func edit(_ job:LocalModelJob) {
        Task {
            if job.receipt?.kind == "zip" {await studio.openDrafts([job])}
            else {await studio.open(job.model)}
        }
    }
}

struct ClosePanelButton: View {
    let studio: Studio
    var body: some View {
        Button(AIText.pick("패널 닫기","Close Panel"),systemImage:"xmark.circle.fill") {studio.panel = nil}
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            .help(AIText.pick("패널 닫기","Close Panel"))
    }
}
