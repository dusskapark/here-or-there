import SwiftUI

/// Bundle the offline notice for this public development build.
struct PrivacyPolicyDocument: View {
    static let policy = Bundle.main.url(forResource: "Privacy." + L10n.language, withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let policy = Self.policy {
                    let lines = policy.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("# ") }
                    ForEach(lines.indices, id: \.self) { index in
                        paragraph(lines[index])
                    }
                } else {
                    Text(L10n.text("문서를 불러오지 못했습니다. 앱 정보 및 지원에서 온라인 처리방침을 열어 주세요."))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled).lineSpacing(3).padding(20)
        }
    }

    // Keep headings and links readable, and let the three-column data table
    // wrap naturally in the narrow settings window.
    @ViewBuilder private func paragraph(_ line: String) -> some View {
        if line.hasPrefix("#") {
            Text(String(line.drop(while: { $0 == "#" || $0 == " " })))
                .font(line.hasPrefix("###") ? .headline : .title3.bold()).padding(.top, 6)
        } else if line.hasPrefix("|") {
            if !line.hasPrefix("| ---") {
                let cells = line.split(separator: "|")
                HStack(alignment: .top, spacing: 12) {
                    ForEach(cells.indices, id: \.self) { index in
                        Text(cells[index].trimmingCharacters(in: .whitespaces))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.font(.callout)
                Divider()
            }
        } else {
            let value = line.hasPrefix("- ") ? "• " + line.dropFirst(2) : line
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            Text((try? AttributedString(markdown: value, options: options)) ?? AttributedString(value))
        }
    }
}

struct OpenSourceNotice: Decodable, Identifiable {
    struct Package: Decodable {
        let name, version, license: String
    }
    let title: String
    let packages: [Package]
    let text: String
    var id: String { packages.map { $0.name + "@" + $0.version }.joined(separator: ",") }
    var licenses: String { Set(packages.map(\.license)).sorted().joined(separator: " · ") }

    static let all: [Self] = {
        guard let url = Bundle.main.url(forResource: "OpenSourceNotices", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        var notices = (try? JSONDecoder().decode([Self].self, from: data)) ?? []
        if let framework = Bundle.main.privateFrameworksURL?.appendingPathComponent("HomeEngine.framework"),
           let data = try? Data(contentsOf: framework.appendingPathComponent("Resources/Licenses.json")),
           let extra = try? JSONDecoder().decode([Self].self, from: data) {
            notices.append(contentsOf: extra)
        }
        return notices
    }()
}

struct OpenSourceSettings: View {
    @State private var reading: OpenSourceNotice?

    var body: some View {
        Form {
            Section {
                if OpenSourceNotice.all.isEmpty {
                    Text(L10n.text("라이선스 목록을 불러오지 못했습니다."))
                }
                ForEach(OpenSourceNotice.all) { notice in
                    Button {
                        reading = notice
                    } label: {
                        HStack {
                            Text(notice.title)
                            if notice.packages.count > 1 {
                                Text(L10n.text("패키지 {0}개", notice.packages.count)).foregroundStyle(.secondary)
                            } else if let package = notice.packages.first {
                                Text(verbatim: package.version).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(notice.licenses).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $reading) { notice in
            SettingsDocument(title: notice.title) {
                ForEach(notice.packages, id: \.name) { package in
                    LabeledContent("\(package.name) \(package.version)", value: package.license)
                }
                Divider()
                Text(verbatim: notice.text).font(.system(.callout, design: .monospaced))
            }
        }
    }
}

private struct SettingsDocument<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Button(L10n.text("완료")) { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled).lineSpacing(3).padding(20)
            }
        }
        .frame(width: 572, height: 460)
        .onExitCommand { dismiss() }
    }
}
