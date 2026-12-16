import SwiftUI

/// Counters refer to a phase (pairs, then sections), never to elapsed time.
struct ReconstructionStep: Equatable, Sendable {
    enum Phase { case analyzing, matching, stereo, assembling }
    let phase: Phase
    let completed: Int
    let total: Int

    init(_ row: Fields = [:]) {
        switch row["phase"] as? String {
        case "matching": phase = .matching
        case "stereo": phase = .stereo
        case "fusion", "modeling", "geometry_ready": phase = .assembling
        default: phase = .analyzing
        }
        total = phase == .matching || phase == .stereo ? max(0,row["total"] as? Int ?? 0) : 0
        completed = min(total, max(0,row["completed"] as? Int ?? 0))
    }

    var fraction: Double? { total > 0 ? Double(completed)/Double(total) : nil }

    func title(korean: Bool) -> String {
        switch phase {
        case .analyzing: return korean ? "촬영 사진 분석 중" : "Analyzing photos"
        case .matching: return korean ? "촬영 구간 맞추는 중" : "Aligning scans"
        case .stereo: return korean ? "공간 깊이 계산 중" : "Estimating depth"
        case .assembling: return korean ? "한 공간으로 합치는 중" : "Reconstructing space"
        }
    }
}

struct ReconstructionProgress: View {
    let step: ReconstructionStep
    var korean = L10n.language == "ko"
    var body: some View {
        HStack(spacing:12) {
            Image(systemName:"cube.transparent").foregroundStyle(.secondary)
            Text(step.title(korean:korean)).font(.callout.weight(.medium))
            ProgressView(value:step.fraction).progressViewStyle(.linear).frame(minWidth:90, maxWidth:180)
            if step.total > 0 {
                Text("\(step.completed)/\(step.total)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children:.combine)
    }
}

extension Studio {
    /// The worker belongs to the editor. Closing the prompt sheet, revoking a
    /// photo grant or requesting a second prompt must not restart the worker.
    func followReconstruction(_ job: UUID) {
        guard projectJob != job else {return}
        projectJob = job
        projectProgress = ReconstructionStep()
        projectResult = nil
        Task { @MainActor [weak self] in
            while self?.projectJob == job {
                let snapshot = await Task.detached(priority:.utility) { () -> (String,ReconstructionStep) in
                    let row = (try? ModelStore().homeStatus(job)) ?? [:]
                    return (row["status"] as? String ?? "failed", ReconstructionStep(row))
                }.value
                guard let self, self.projectJob == job else {return}
                if snapshot.0 != "running" {
                    self.projectJob = nil
                    self.projectResult = snapshot.0
                    self.projectProgress = nil
                    if self.sheet == nil { self.toast(self.projectMessage(korean:L10n.language == "ko")) }
                    return
                }
                if self.projectProgress != snapshot.1 { self.projectProgress = snapshot.1 }
                try? await Task.sleep(for:.milliseconds(500))
            }
        }
    }

    func projectMessage(korean: Bool) -> String {
        switch projectResult {
        case "saved": return korean ? "복원이 끝났습니다. ‘복원 결과’에서 확인하세요." : "Reconstruction complete. Open Scan Results."
        case "needs_review": return korean ? "구간을 연결하지 못해 따로 저장했습니다." : "Could not align the scans. Sections were saved separately."
        default: return korean ? "복원이 중단되었습니다. 원본을 확인한 후 다시 시도하세요." : "Reconstruction stopped. Check the scan and try again."
        }
    }
}
