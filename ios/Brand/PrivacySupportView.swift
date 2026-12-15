import SwiftUI

/// Links come from the shipping configuration. Offline guidance is available
/// even in development builds with no published support or policy page.
struct PrivacySupportView: View {
    #if !os(macOS)
    @Environment(\.dismiss) private var dismiss
    #endif

    private static func publishedPage(_ key: String) -> URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              let url = URL(string: value), url.scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    private var policy: URL? { Self.publishedPage("HOTPrivacyPolicyURL") }
    static var support: URL? { publishedPage("HOTSupportURL") }

    var body: some View {
        #if os(macOS)
        content.formStyle(.grouped)
        #else
        NavigationStack {
            content
                .navigationTitle(L10n.text("개인정보 및 지원"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.text("완료")) { dismiss() }.accessibilityIdentifier("privacy.done")
                    }
                }
        }
        #endif
    }

    private var content: some View {
        Form {
            #if !os(macOS)
            if policy != nil || Self.support != nil {
                Section {
                    if let policy { Link(L10n.text("개인정보 처리방침"), destination: policy).accessibilityIdentifier("privacy.policy") }
                    if let support = Self.support { Link(L10n.text("고객 지원"), destination: support).accessibilityIdentifier("privacy.support") }
                }
            }
            UsageAnalyticsSection()
            #endif
            Section(L10n.text("기기에 저장되는 자료")) {
                #if os(macOS)
                Text(L10n.text("공간과 배치안, 보관함 가구는 이 Mac에 저장됩니다. 촬영본을 연결하면 원본 ZIP과 사진 미리보기도 저장됩니다."))
                #else
                Text(L10n.text("공간과 배치안, 가져온 모델은 이 기기에 저장됩니다. 촬영을 시작하면 카메라를 사용해 사진과 방 안의 상대 위치를 기록합니다. 지원 기기에서는 벽과 가구의 치수도 기록합니다."))
                #endif
                Text(L10n.text("상품 주소와 붙여넣은 규격은 기기에서 읽습니다. 등록한 가구에는 상품 주소와 확인한 치수가 저장됩니다."))
            }
            Section(L10n.text("기기 밖으로 전달되는 자료")) {
                Text(L10n.text("ZIP에는 집 내부 사진과 측정 기록이 들어갈 수 있습니다. 사진이 없는 3D 파일에서도 방 구조와 가구 배치를 볼 수 있습니다. 공유 전에 파일과 받는 사람을 확인하세요."))
                #if os(macOS)
                Text(L10n.text("외부 AI 앱에서 요청한 가구는 이 Mac의 보관함에 저장하거나 현재 공간에 배치할 수 있습니다. 외부 AI 앱에는 촬영 구간 수와 작업 상태가 전달될 수 있습니다. 대화에서 3D 미리보기를 열면 모델의 모양과 색상도 전달됩니다. 연결을 중지하려면 설정의 ‘MCP 서버’ 탭에서 서버를 끄세요."))
                #endif
            }
            Section(L10n.text("자료 삭제")) {
                #if os(macOS)
                Text(L10n.text("왼쪽 위 공간 이름을 누르고 ‘공간 삭제’를 선택하세요. 보관함 가구와 플러그인으로 저장한 모델은 남습니다."))
                #else
                Text(L10n.text("‘내 공간’에서 공간 카드를 길게 눌러 ‘이 공간의 촬영 데이터 삭제’를 선택하세요. 평면도, 가져온 모델과 배치 기록은 남습니다."))
                #endif
                Text(L10n.text("내보낸 파일과 다른 기기나 서비스에 전달한 사본은 해당 위치에서 따로 삭제하세요."))
            }
            Section(L10n.text("지원 요청 시")) {
                Text(L10n.text("기기 종류, 운영체제와 문제가 생긴 단계를 알려 주세요. 집 주소, 실내 사진이나 촬영 ZIP은 보내지 마세요."))
                #if os(macOS)
                if let support = Self.support { Link(L10n.text("고객 지원"), destination: support) }
                if let policy { Link(L10n.text("온라인 개인정보 처리방침"), destination: policy).accessibilityIdentifier("privacy.policy") }
                #else
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    LabeledContent(L10n.text("앱 버전"), value: "\(version) (\(build))")
                }
                #endif
            }
        }
        .textSelection(.enabled)
    }
}

/// Both native apps own this preference. The Mac's local helper only reads the Mac grant.
struct UsageAnalyticsSection: View {
    @State private var enabled = UsageAnalytics.isEnabled
    @State private var code = ""
    @FocusState private var editingCode: Bool
    @State private var status: String?
    @State private var failed = false

    var body: some View {
        if UsageAnalytics.isConfigured || enabled {
            Section {
                Toggle(isOn: Binding(get: { enabled }, set: update)) {
                    Label(L10n.text("사용 분석 공유"), systemImage: "chart.bar")
                }
                .toggleStyle(.switch)
                .accessibilityIdentifier("analytics.enabled")
                if failed {
                    Text(L10n.text("선택을 저장하지 못했습니다. 다시 시도해 주세요.")).foregroundStyle(.red)
                }
                if enabled && UsageAnalytics.isConfigured {
                    HStack {
                        TextField(L10n.text("캠페인 코드 (선택)"), text: $code)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.asciiCapable)
                            .submitLabel(.done)
                            #endif
                            .focused($editingCode)
                            .onSubmit { applyCode() }
                            .accessibilityIdentifier("analytics.code")
                            .onChange(of: code) { _, _ in status = nil }
                        Button(L10n.text("적용"), action: applyCode)
                            .buttonStyle(.borderless)
                            .disabled(code.isEmpty || status != nil)
                            .accessibilityIdentifier("analytics.apply")
                    }
                    if let status { Text(status).font(.caption).accessibilityIdentifier("analytics.result") }
                }
            } footer: {
                Text(L10n.text("선택 사항입니다. 켜면 앱 및 기기 정보, 임의의 앱 설치 ID, 사용한 기능, MCP 앱 종류와 캠페인 코드가 Google Analytics로 전송됩니다. Google은 IP로 대략적인 지역을 추정합니다. 사진, 치수, URL과 대화는 분석에서 제외됩니다. 끄면 전송을 중단하고 이 기기의 분석 ID와 대기 기록을 지웁니다."))
            }
        }
    }

    private func applyCode() {
        guard !code.isEmpty, status == nil else { return }
        editingCode = false
        let accepted = UsageAnalytics.applyCode(code.trimmingCharacters(in: .whitespacesAndNewlines))
        status = L10n.text(accepted ? "코드를 적용했습니다." : "코드를 확인해 주세요.")
    }

    private func update(_ value: Bool) {
        editingCode = false
        failed = !UsageAnalytics.setEnabled(value)
        enabled = UsageAnalytics.isEnabled
        status = nil
        code = ""
    }
}
