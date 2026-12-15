import SwiftUI

/// Links come from the shipping configuration. Offline guidance is available
/// even in development builds with no published support or policy page.
struct PrivacySupportView: View {
    @Environment(\.dismiss) private var dismiss

    private func publishedPage(_ key: String) -> URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              let url = URL(string: value), url.scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    private var policy: URL? { publishedPage("HOTPrivacyPolicyURL") }
    private var support: URL? { publishedPage("HOTSupportURL") }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            HStack {
                Text("개인정보 및 지원").font(.title2.bold())
                Spacer()
                Button("완료") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            Divider()
            content.formStyle(.grouped)
        }
        .frame(width: 540, height: 570)
        #else
        NavigationStack {
            content
                .navigationTitle("개인정보 및 지원")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("완료") { dismiss() }.accessibilityIdentifier("privacy.done")
                    }
                }
        }
        #endif
    }

    private var content: some View {
        Form {
            if policy != nil || support != nil {
                Section {
                    if let policy { Link("개인정보 처리방침", destination: policy).accessibilityIdentifier("privacy.policy") }
                    if let support { Link("고객 지원", destination: support).accessibilityIdentifier("privacy.support") }
                }
            }
            Section("기기에 저장되는 자료") {
                #if os(macOS)
                Text("공간과 배치안, 보관함 가구는 이 Mac에 저장됩니다. 촬영본을 연결하면 원본 ZIP과 사진 미리보기도 저장됩니다.")
                #else
                Text("공간과 배치안, 가져온 모델은 이 기기에 저장됩니다. 촬영을 시작하면 카메라를 사용해 사진과 방 안의 상대 위치를 기록합니다. 지원 기기에서는 벽과 가구의 치수도 기록합니다.")
                #endif
            }
            Section("기기 밖으로 전달되는 자료") {
                Text("ZIP에는 집 내부 사진과 측정 기록이 들어갈 수 있습니다. 사진이 없는 3D 파일에서도 방 구조와 가구 배치를 볼 수 있습니다. 공유 전에 파일과 받는 사람을 확인하세요.")
                Text("IKEA 제품을 조회하면 제품 주소와 IP 주소가 IKEA에 전달될 수 있습니다. 조회할 때 집 사진이나 모델을 첨부하지 않습니다.")
                #if os(macOS)
                Text("외부 AI와 연결하면 촬영 구간 수와 작업 상태가 전달될 수 있습니다. 대화에서 3D 미리보기를 열면 모델의 모양과 색상도 전달됩니다. 연결을 중지하려면 ‘AI 연결’ 메뉴에서 ‘MCP 서버 끄기’를 선택하세요.")
                #endif
            }
            Section("자료 삭제") {
                #if os(macOS)
                Text("왼쪽 위 공간 이름을 누르고 ‘공간 삭제’를 선택하세요. 보관함 가구와 플러그인으로 저장한 모델은 남습니다.")
                #else
                Text("‘내 공간’에서 공간 카드를 길게 눌러 ‘이 공간의 촬영 데이터 삭제’를 선택하세요. 평면도, 가져온 모델과 배치 기록은 남습니다.")
                #endif
                Text("내보낸 파일과 다른 기기나 서비스에 전달한 사본은 해당 위치에서 따로 삭제하세요.")
            }
            Section("지원 요청 시") {
                Text("기기 종류, 운영체제와 문제가 생긴 단계를 알려 주세요. 집 주소, 실내 사진이나 촬영 ZIP은 보내지 마세요.")
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    LabeledContent("앱 버전", value: "\(version) (\(build))")
                }
            }
        }
        .textSelection(.enabled)
    }
}
